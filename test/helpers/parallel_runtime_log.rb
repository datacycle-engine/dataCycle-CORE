# frozen_string_literal: true

require 'fileutils'

module DataCycleCore
  # Per-file runtimes for parallel_tests: once tmp/parallel_runtime_test.log covers two thirds of
  # the test files, it balances its workers by those times instead of by file size. Core CI caches
  # the log between pipelines.
  #
  # parallel_tests' own RuntimeLogger wraps Minitest 5's Runnable.run, which Minitest 6 calls once
  # per test, so it would leave out the before(:all) blocks 415 of our test files build their data
  # in. SuiteTimer times run_suite instead: one test class, its hooks included.
  module ParallelRuntimeLog
    LOG = 'tmp/parallel_runtime_test.log'
    WORKER_LOGS = 'tmp/parallel_runtime'

    # Prepended to Minitest::Runnable.singleton_class by record_suites!.
    module SuiteTimer
      def run_suite(reporter, options = {})
        started = Minitest.clock_time
        super.tap { ParallelRuntimeLog.record(self, Minitest.clock_time - started) }
      end
    end

    class << self
      # Times every test class this parallel_tests worker runs, into a log of the worker's own.
      def record_suites!
        FileUtils.mkdir_p(WORKER_LOGS)
        @worker_log = File.expand_path("#{ENV['TEST_ENV_NUMBER'].presence || 1}.log", WORKER_LOGS)
        Minitest::Runnable.singleton_class.prepend(SuiteTimer)
      end

      # @param suite [Class] the test class that ran
      # @param seconds [Float] how long it took
      def record(suite, seconds)
        test = suite.methods_matching(/\Atest_/).first
        return if test.nil?

        file = suite.instance_method(test).source_location.first.delete_prefix("#{Dir.pwd}/")
        File.write(@worker_log, "#{file}:#{seconds}\n", mode: 'a')
      end

      # Runs the suite, then replaces LOG with the per-file sums the workers recorded. A block that
      # raises (a red run) leaves LOG as it was, and so do workers that recorded nothing, as in a
      # host project, whose test_helper never calls record_suites!.
      def recording
        FileUtils.rm_rf(WORKER_LOGS)
        yield
        write_log
      end

      private

      def write_log
        lines = Dir[File.join(WORKER_LOGS, '*.log')].flat_map { |log| File.readlines(log, chomp: true) }
        return if lines.empty?

        seconds = lines.each_with_object(Hash.new(0.0)) do |line, sums|
          file, _, time = line.rpartition(':')
          sums[file] += time.to_f
        end
        File.write(LOG, seconds.sort.map { |file, time| "#{file}:#{time.round(2)}\n" }.join)
      end
    end
  end
end
