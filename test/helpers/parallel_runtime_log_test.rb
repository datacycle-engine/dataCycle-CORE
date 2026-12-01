# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ParallelRuntimeLogTest < DataCycleCore::TestCases::ActiveSupportTestCase
    def in_scratch_dir(&)
      Dir.mktmpdir { |dir| Dir.chdir(dir, &) }
    end

    def write_worker_log(worker, *lines)
      FileUtils.mkdir_p(ParallelRuntimeLog::WORKER_LOGS)
      File.write(File.join(ParallelRuntimeLog::WORKER_LOGS, "#{worker}.log"), lines.map { |line| "#{line}\n" }.join)
    end

    def write_runtime_log(content)
      FileUtils.mkdir_p(File.dirname(ParallelRuntimeLog::LOG))
      File.write(ParallelRuntimeLog::LOG, content)
    end

    test 'the runtime log sums the classes of each file over every worker' do
      in_scratch_dir do
        write_runtime_log("test/gone_test.rb:9.0\n")

        ParallelRuntimeLog.recording do
          write_worker_log(1, 'test/a_test.rb:1.5', 'test/b_test.rb:2.004', 'test/a_test.rb:0.25')
          write_worker_log(2, 'test/c_test.rb:3.0')
        end

        assert_equal "test/a_test.rb:1.75\ntest/b_test.rb:2.0\ntest/c_test.rb:3.0\n", File.read(ParallelRuntimeLog::LOG)
      end
    end

    test 'a red run keeps the runtimes of the last green one' do
      in_scratch_dir do
        write_runtime_log("test/a_test.rb:9.0\n")

        assert_raises(RuntimeError) do
          ParallelRuntimeLog.recording do
            write_worker_log(1, 'test/a_test.rb:1.0')
            raise 'red'
          end
        end

        assert_equal "test/a_test.rb:9.0\n", File.read(ParallelRuntimeLog::LOG)
      end
    end

    test 'workers that recorded nothing leave the runtime log alone' do
      in_scratch_dir do
        write_runtime_log("test/a_test.rb:9.0\n")
        write_worker_log(1, 'test/a_test.rb:1.0')

        ParallelRuntimeLog.recording { nil }

        assert_equal "test/a_test.rb:9.0\n", File.read(ParallelRuntimeLog::LOG)
      end
    end
  end
end
