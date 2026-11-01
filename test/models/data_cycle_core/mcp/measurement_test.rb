# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Mcp
    class MeasurementTest < DataCycleCore::TestCases::ActiveSupportTestCase
      # What Measurement.refresh_after_response reads off a request: Puma's env carries the
      # rack.response_finished callbacks it runs once the response has gone out.
      Request = Struct.new(:env)

      setup do
        @measured = 0
        @request = Request.new({ 'rack.response_finished' => [] })
        @response = ActionDispatch::Response.new
      end

      test 'a fresh measurement is served without measuring again' do
        2.times { measure }

        assert_equal 1, @measured
      end

      test 'a stale measurement is served as it is and measured anew after the response' do
        measure

        travel(Measurement::FRESH_TTL + 1.minute) do
          assert_equal 1, measure_in_request
          assert_equal 1, @measured

          respond

          assert_equal 2, measure
          assert_equal 2, @measured
        end
      end

      test 'concurrent requests leave a stale measurement to a single refresh' do
        measure

        travel(Measurement::FRESH_TTL + 1.minute) do
          2.times { measure_in_request }

          assert_equal 1, callbacks.size
        end
      end

      test 'without a response to refresh after, a stale measurement is measured anew right away' do
        measure

        travel(Measurement::FRESH_TTL + 1.minute) do
          assert_equal 2, measure
        end
      end

      test 'a measurement older than STALE_TTL is measured while the caller waits' do
        measure

        travel(Measurement::STALE_TTL + 1.minute) do
          assert_equal 2, measure_in_request
          assert_empty callbacks
        end
      end

      test 'a stale measurement read while another is measured is measured anew rather than served into it' do
        measure

        travel(Measurement::FRESH_TTL + 1.minute) do
          other = in_request { Measurement.cached('measurement_test_other', 'SELECT 1') { measure } }

          assert_equal 2, other
          assert_empty callbacks
        end
      end

      test 'a response that leaves a refresh behind closes its connection' do
        measure_in_request

        assert_nil @response.get_header('Connection')

        travel(Measurement::FRESH_TTL + 1.minute) do
          measure_in_request

          assert_equal 'close', @response.get_header('Connection')
        end
      end

      test 'a block says when the oldest measurement it read was measured, a stale one included' do
        measured_at = travel_to(1.hour.ago.change(usec: 0)) do
          measure
          Time.current
        end

        assert_equal([1, measured_at], Measurement.oldest_measured_at { measure_in_request })
        assert_equal([:none, nil], Measurement.oldest_measured_at { :none })
      end

      test 'a failed refresh is reported and leaves the next request to try again' do
        measure

        travel(Measurement::FRESH_TTL + 1.minute) do
          in_request { Measurement.cached('measurement_test', 'SELECT 1') { raise 'refresh failed' } }

          assert_error_reported(RuntimeError) { respond }

          measure_in_request

          assert_equal 1, callbacks.size
        end
      end

      private

      def measure
        Measurement.cached('measurement_test', 'SELECT 1') { @measured += 1 }
      end

      def measure_in_request
        in_request { measure }
      end

      def in_request(&)
        Measurement.refresh_after_response(@request, @response, &)
      end

      def callbacks
        @request.env['rack.response_finished']
      end

      def respond
        callbacks.each { |callback| callback.call(@request.env, 200, {}, nil) }
        callbacks.clear
      end
    end
  end
end
