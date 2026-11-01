# frozen_string_literal: true

module DataCycleCore
  module Mcp
    # A measurement that a discovery tool reports -- describe_endpoint's profile, the per-template
    # and per-tree counts, the trees' structure, resolve_place's coverage -- cached by what it depends
    # on, usually its SQL. A tool reporting their numbers states when they were measured
    # (Tools::Base#measured_at); search_contents' counts are not cached.
    #
    # Fresh for FRESH_TTL. An older one, up to STALE_TTL, is served as it is and measured anew once
    # the response has gone out (rack.response_finished, which Puma runs): describe_endpoint, the call
    # every client is told to make first, otherwise kept the first conversation after every
    # FRESH_TTL waiting ~9 s on a copy of hub.datacycle.cloud (1.2 million contents).
    #
    # After the response rather than in a job: the measurement closes over the request's result
    # space (user filters, endpoint), which a job would have to rebuild from ids through another
    # code path, and so under another SQL and another cache key.
    module Measurement
      FRESH_TTL = 15.minutes

      # How old a served measurement can get: a result space nobody asked about for longer is
      # measured while its caller waits, as on its very first call.
      STALE_TTL = 1.day

      # Keeps concurrent requests from measuring the same result space twice.
      REFRESH_LOCK_TTL = 10.minutes

      CALLBACKS_KEY = :data_cycle_core_mcp_measurement_callbacks

      READS_KEY = :data_cycle_core_mcp_measurement_reads

      class << self
        # Lets the measurements read in the block refresh after the response to +request+. Outside
        # of it, or under a server without rack.response_finished (a console, a job, a Rack::Test
        # request), a stale measurement is measured anew right away.
        #
        # A response that leaves a refresh behind closes its connection: Puma runs the refresh on the
        # request's thread and reads the next request on that connection only afterwards, so Open
        # WebUI, which calls Puma directly over one keep-alive connection per MCP session, would have
        # its next tool call wait for the refresh.
        #
        # @param request [ActionDispatch::Request]
        # @param response [ActionDispatch::Response]
        def refresh_after_response(request, response)
          previous = Thread.current[CALLBACKS_KEY]
          callbacks = Thread.current[CALLBACKS_KEY] = request.env['rack.response_finished']
          registered = callbacks.to_a.size
          value = yield
          response.set_header('Connection', 'close') if callbacks.to_a.size > registered
          value
        ensure
          Thread.current[CALLBACKS_KEY] = previous
        end

        # Runs the block and says when the oldest measurement it read was measured, fresh, stale or
        # measured just now.
        #
        # @return [Array(Object, ActiveSupport::TimeWithZone)] the block's value and that time, nil
        #   when the block read none
        def oldest_measured_at
          previous = Thread.current[READS_KEY]
          reads = Thread.current[READS_KEY] = []
          [yield, reads.min]
        ensure
          Thread.current[READS_KEY] = previous
        end

        # @param name [String] what is measured, the readable part of the cache key
        # @param dependencies [Array<String>] everything the measurement depends on, usually its SQL
        # @yieldreturn [Object] the measurement, anything the cache store can serialize. For a stale
        #   one the block runs again after the response, so it must not read a memo the stale value
        #   went into, or the refresh stores that value as freshly measured.
        # @return [Object] the measurement, from the cache unless there is none yet
        def cached(name, *dependencies, &)
          key = "mcp/measurements/#{name}/#{Digest::SHA1.hexdigest(dependencies.join("\n"))}"
          entry = Rails.cache.read(key)

          if entry.blank? || (stale?(entry) && Thread.current[CALLBACKS_KEY].nil?)
            entry = measure_and_store(key, &)
          elsif stale?(entry)
            refresh_later(key, &)
          end

          Thread.current[READS_KEY]&.push(entry[:measured_at])
          entry[:value]
        end

        private

        def stale?(entry)
          entry[:measured_at] <= FRESH_TTL.ago
        end

        # Without callbacks while the block runs, so a stale measurement it reads is measured anew
        # rather than served: served, it would go into this one under this one's measured_at, and a
        # describe_endpoint profile reported a day-old template list as fresh.
        def measure_and_store(key)
          callbacks = Thread.current[CALLBACKS_KEY]
          Thread.current[CALLBACKS_KEY] = nil
          entry = { value: yield, measured_at: Time.current }
          Rails.cache.write(key, entry, expires_in: STALE_TTL)
          entry
        ensure
          Thread.current[CALLBACKS_KEY] = callbacks
        end

        # Puma runs the callbacks last to first, so this one runs before the one completing the
        # request's executor, which Rails registered first: the wrap only holds for a server running
        # them the other way round. Uncached, because the request's query cache is still on.
        def refresh_later(key, &measure)
          lock_key = "#{key}/refreshing"
          return unless Rails.cache.write(lock_key, true, unless_exist: true, expires_in: REFRESH_LOCK_TTL)

          Thread.current[CALLBACKS_KEY] << lambda do |*|
            Rails.application.executor.wrap do
              Rails.error.handle(context: { mcp_measurement: key }) do
                ActiveRecord::Base.uncached { measure_and_store(key, &measure) }
              end
            end
          ensure
            Rails.cache.delete(lock_key)
          end
        end
      end
    end
  end
end
