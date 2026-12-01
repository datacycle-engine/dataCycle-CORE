# frozen_string_literal: true

require 'test_helper'
require 'minitest/spec'
require 'helpers/minitest_spec_helper'

module DataCycleCore
  # MinitestHookHelper wraps every test class in a transaction, MinitestSpecHelper also every spec,
  # and both roll it back with ActiveRecord::Rollback, which the transaction swallows. An exception
  # that escapes a test has to pass through them to minitest-hooks, which reports it. A Rollback
  # raised from an ensure replaced it, so nothing was reported and the run passed.
  class MinitestHookHelperTest < DataCycleCore::TestCases::ActiveSupportTestCase
    # Runs +klass+ on its own, not as part of the suite it registered with.
    #
    # @return [Array<String>] the messages of the errors and failures its run reported
    def problems_of(klass)
      Minitest::Runnable.runnables.delete(klass)
      reporter = Minitest::StatisticsReporter.new(StringIO.new)
      klass.run_suite(reporter)
      reporter.results.flat_map(&:failures).map(&:message)
    end

    test 'an exception that escapes a test is reported' do
      raising = Class.new(DataCycleCore::TestCases::ActiveSupportTestCase) do
        def self.name = 'RaisingAfterItsTest'

        def around
          super
          raise 'raised after the test'
        end

        test('passes by itself') { pass }
      end

      assert_match(/raised after the test/, problems_of(raising).join)
    end

    test 'an exception raised inside the transaction of a spec is reported' do
      raising = Module.new do
        def around
          super
          raise 'raised inside the transaction of the spec'
        end
      end
      spec = Class.new(Minitest::Spec) do
        include DataCycleCore::MinitestSpecHelper
        include raising

        def self.name = 'RaisingInsideItsSpec'

        it('passes by itself') { pass }
      end

      assert_match(/raised inside the transaction of the spec/, problems_of(spec).join)
    end
  end
end
