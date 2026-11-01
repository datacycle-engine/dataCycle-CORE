# frozen_string_literal: true

module DataCycleCore
  module Generic
    module Common
      module ImportFunctionsHelper
        # How long one forked page of #import_sequential may run. A page of 100 items takes seconds to
        # minutes, so this only ends a page that will never finish: the contentdesk images page that
        # deadlocked in an inherited libvips pool (see DataCycleCore::Libvips) held the importers
        # worker, and every import queued behind it, for five days. An external system whose pages
        # legitimately run longer sets default_options.page_timeout in seconds. An aggregate step runs
        # all of its items as one page, which no per-page limit fits, so it runs without one.
        PAGE_TIMEOUT = 1.hour

        def page_timeout(options)
          options[:page_timeout] || PAGE_TIMEOUT
        end

        # Runs the block, one page of #import_sequential, in a forked process.
        # @param timeout [Numeric, nil] seconds, see #await_page_process
        # @param progress [Proc] how many items the page got through, asked in the process once the
        #   block is done
        # @return [Array(Hash, Process::Status), nil] the report the process wrote (+:count+,
        #   +:timestamp+ and the rebuilt +:error+, nil if it wrote none) and its exit status, nil if it
        #   was killed
        def run_page_process(timeout, progress:)
          read, write = IO.pipe
          pid = Process.fork do
            read.close
            yield
          rescue StandardError => e
            error = e
            raise
          ensure
            Marshal.dump(
              {
                count: progress.call,
                timestamp: Time.current,
                error_message: error&.message,
                error_class: error&.class&.name,
                error_backtrace: error&.backtrace
              },
              write
            )
            write.close
          end

          write.close
          output, status = await_page_process(pid, read, timeout)
          read.close
          return if status.nil?

          [page_report(output), status]
        end

        # Reads what a forked page process writes to +read+ until it closes the pipe, then reaps the
        # process, both within +timeout+. A process still running at the deadline is killed: one stuck
        # in a native lock never runs a TERM handler.
        # @param pid [Integer]
        # @param read [IO] the read end of the pipe the process reports through
        # @param timeout [Numeric, nil] seconds, nil to wait for as long as the process runs
        # @return [Array(String, Process::Status), nil] what the process wrote and its exit status, nil
        #   if it was killed
        def await_page_process(pid, read, timeout)
          return read.read, Process.wait2(pid).last if timeout.nil?

          deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout.to_f
          output = read_until_closed(read, deadline)
          status = wait_for_exit(pid, deadline) unless output.nil?
          return output, status unless status.nil?

          Process.kill('KILL', pid)
          Process.waitpid(pid)
          nil
        end

        def each_locale(locales)
          locales.each do |locale|
            yield(locale.to_sym)
          end
        end

        def init_logging(utility_object)
          logging = utility_object.init_logging(:import)
          yield(logging)
        ensure
          logging.close if logging.respond_to?(:close)
        end

        def filter_object?(iterator)
          return true if iterator.blank?

          iterator.parameters.size >= 1 && iterator.parameters.any? { |k| k[0].in?([:key, :keyreq]) && k[1] == :filter_object }
        end

        def filtered_items(iterator, locale, filter_object)
          if filter_object?(iterator)
            iterator.call(filter_object:)
          else
            iterator.call(filter_object.mongo_item, locale, filter_object.legacy_source_filter)
          end
        end

        private

        # @return [Hash, nil] nil if the process wrote nothing
        def page_report(output)
          return if output.empty?

          data = Marshal.load(output) # rubocop:disable Security/MarshalLoad
          {
            count: data[:count],
            timestamp: data[:timestamp],
            error: DataCycleCore::ErrorService.rebuild(data[:error_class], data[:error_message], data[:error_backtrace])
          }
        end

        # @return [String, nil] everything written before the pipe closed, nil if it was still open at
        #   the deadline
        def read_until_closed(read, deadline)
          output = ''.b

          loop do
            chunk = read.read_nonblock(65_536, exception: false)
            return output if chunk.nil?
            return if chunk == :wait_readable && read.wait_readable(seconds_until(deadline)).nil?

            output << chunk if chunk.is_a?(String)
          end
        end

        # @return [Process::Status, nil] nil if the process had not exited by the deadline
        def wait_for_exit(pid, deadline)
          loop do
            _, status = Process.wait2(pid, Process::WNOHANG)
            return status unless status.nil?
            return if seconds_until(deadline).zero?

            sleep(0.01)
          end
        end

        def seconds_until(deadline)
          [deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC), 0].max
        end
      end
    end
  end
end
