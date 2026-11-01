# frozen_string_literal: true

module DataCycleCore
  # Forks for tests whose subject only shows in a child process. A child that leaves through
  # Process.fork's own exit runs the at_exit handlers it inherited from the test process, SimpleCov's
  # among them: SimpleCov then writes the lines the child covered as a result of its own, named
  # "Minitest (subprocess: 1)", which the report merges and coverage/.resultset.json carries into
  # later runs. So every child here leaves through +exit!+.
  module ForkHelper
    # Forks a child that gets the write end of a pipe and leaves through +exit!+ once the block is
    # done, with status 1 and its error on stderr if it raised. A child that never gets there is the
    # caller's to kill.
    # @return [Array(Integer, IO)] the child's pid and the read end of the pipe
    def fork_with_pipe
      read, write = IO.pipe
      pid = Process.fork do
        read.close
        yield(write)
        exit!(0)
      rescue Exception => e # rubocop:disable Lint/RescueException
        warn(e.full_message)
        exit!(1)
      end
      write.close

      return pid, read
    end

    # Called in a child that the code under test forks, and that therefore ends through
    # Process.fork's own exit: the at_exit hook registered here runs before the inherited ones and
    # leaves through +exit!+, with status 1 when an error ends the child and 0 otherwise.
    def skip_inherited_at_exit_handlers
      at_exit { exit!($ERROR_INFO.nil?) }
    end
  end
end

ActiveSupport.on_load(:active_support_test_case) { include DataCycleCore::ForkHelper }
