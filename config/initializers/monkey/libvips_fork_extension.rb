# frozen_string_literal: true

raise 'Process._fork is no longer available, check patch!' unless Process.respond_to?(:_fork)

module DataCycleCore
  # Process.fork, Kernel#fork and IO.popen('-') all run through Process._fork; Process.spawn and
  # system do not, and their child execs before it could touch libvips.
  module LibvipsForkExtension
    def _fork
      DataCycleCore::Libvips.await_workers_exit

      super
    end
  end
end

Process.singleton_class.prepend(DataCycleCore::LibvipsForkExtension)
