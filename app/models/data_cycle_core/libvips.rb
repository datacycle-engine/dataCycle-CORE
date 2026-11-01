# frozen_string_literal: true

module DataCycleCore
  # libvips (8.16) runs pixel work on "libvips worker" threads and keeps up to two of them idle for
  # 15 s after their last task. It hands new work to an idle worker by counting how many idle, never
  # by looking for the thread. A child forked while one idles inherits that count but not the thread,
  # so its first pixel operation is queued for a worker that does not exist and waits forever. The contentdesk image import hung
  # for five days that way: saving a new DataCycleCore::Image renders its thumbnail in the importer,
  # and the page forked 13 s later rendered that image's next variant.
  #
  # libvips offers no setting for that idle time. VIPS_MAX_THREADS would make it worse: a fixed pool
  # whose workers never exit, so no fork after the first pixel operation would be safe.
  module Libvips
    WORKER_THREAD_NAME = 'libvips worker'

    # Above the 15.5 s an idle worker lives (0.5 s waiting for a next task, then 15 s idle), so
    # running out of it means the workers are busy, not idle.
    WORKERS_EXIT_TIMEOUT = 20

    class << self
      # Waits until this process has no libvips worker threads left, so the child of the fork that
      # follows starts workers of its own. Runs before every fork, from
      # config/initializers/monkey/libvips_fork_extension.rb. Workers still there at the deadline are
      # busy rather than idle, so the fork goes ahead with a warning instead of waiting on.
      # @param timeout [Numeric] seconds
      # @return [void]
      def await_workers_exit(timeout = WORKERS_EXIT_TIMEOUT)
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout

        until worker_threads.zero?
          if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
            Rails.logger.warn('[Libvips] forking while libvips worker threads are busy, a child running libvips can hang')
            return
          end

          sleep(0.1)
        end
      end

      # Counted from /proc, which only Linux has; on a macOS host this answers 0 and nothing waits.
      # @return [Integer] how many libvips worker threads this process runs
      def worker_threads
        return 0 unless defined?(::Vips)

        Dir.glob('/proc/self/task/*/comm').count do |path|
          File.read(path).chomp == WORKER_THREAD_NAME
        rescue SystemCallError
          false
        end
      end
    end
  end
end
