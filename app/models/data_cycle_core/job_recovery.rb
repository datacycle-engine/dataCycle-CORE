# frozen_string_literal: true

module DataCycleCore
  # Resumes jobs whose worker died without deregistering, before SolidQueue fails them.
  #
  # SolidQueue covers the graceful path by itself: on shutdown the supervisor deregisters and
  # cascades to its supervisees (+SolidQueue::Process#deregister+), and destroying a worker row
  # releases that worker's claimed executions back to +ready+
  # (+SolidQueue::Process::Executor#release_all_claimed_executions+). Jobs interrupted by a deploy
  # therefore resume on their own, as long as the container's +stop_grace_period+ leaves the
  # supervisor enough time to get there — which is why +SolidQueue.shutdown_timeout+ is kept short.
  #
  # This is the safety net for the ungraceful path: the jobs container is SIGKILLed or its host
  # crashes. There the worker rows survive holding their claims, and the gem's own maintenance
  # would *fail* those jobs (+ProcessPrunedError+) rather than resume them. +retry_on+ never sees
  # such a failure because it happens outside +perform+.
  #
  # A job SolidQueue has already failed for a lost process stays failed. Such failures happen
  # whenever a worker dies, e.g. an OOM kill its supervisor survives (+ProcessExitError+), but
  # this runs when the next supervisor starts, so requeueing them would re-run jobs that failed
  # days before: a full import killed on Monday would re-run at Thursday's deploy. A deploy loses
  # nothing by that: datacycle-gitlab's deploy job stops the jobs container, so no supervisor is
  # up to fail the deploy's own jobs until the new one starts, and that one runs this before its
  # first prune.
  #
  # Replaces the +Delayed::Job+ era +locked_by+/+locked_at+ reset. A starting supervisor calls it
  # (config/initializers/solid_queue.rb), and so does +db:restore+ after loading a dump.
  module JobRecovery
    class << self
      # @return [Hash{Symbol=>Integer}] number of rows handled per step
      def unlock
        {
          released_from_dead_processes: release_claims_of_dead_processes,
          released_orphaned_claims: release_orphaned_claims
        }
      end

      # Releases what an earlier run of the supervisor's container left claimed, however recent its
      # heartbeat. Docker sets a container's hostname to its id (e.g. e59240c4404a) and keeps it
      # across restarts, and a stopping container takes all its processes with it, so every other
      # row under that hostname belongs to a run that is gone, as long as no two running containers
      # share it: an explicit +hostname:+ on a scaled service would release its replicas' live
      # claims. A deploy recreates the container under a new id, which leaves its predecessor to
      # +release_claims_of_dead_processes+.
      # @param supervisor [SolidQueue::Supervisor] one running its start hooks, so before it forks
      #   anything that would register under its hostname
      # @return [Integer] number of claims released
      def release_claims_of_previous_run(supervisor)
        previous_run = SolidQueue::Process
          .where(hostname: supervisor.hostname)
          .where.not(id: supervisor.process_id)
          .reject { |process| still_running?(process) }

        release_claims_of(previous_run)
      end

      # +db:restore+ runs +dc:jobs:unlock+ after loading a dump that may predate SolidQueue, and a
      # project's own container setup script can run it before a fresh installation is migrated.
      # One table is enough to ask for: the gem creates all of them in a single migration.
      # @return [Boolean]
      def tables_exist?
        SolidQueue::Job.table_exists?
      rescue ActiveRecord::NoDatabaseError, ActiveRecord::ConnectionNotEstablished
        false
      end

      private

      # Only processes whose heartbeat stopped longer than +process_alive_threshold+ ago are
      # touched, so running workers keep their claims, and a process that died more recently is
      # left to +release_claims_of_previous_run+, or for +SolidQueue::Process.prune+ to fail.
      def release_claims_of_dead_processes
        release_claims_of(SolidQueue::Process.prunable.to_a)
      end

      # Deregistering a dead process releases its claimed jobs back to +ready+, whereas
      # +SolidQueue::Process.prune+ would fail them.
      # @param processes [Array<SolidQueue::Process>]
      # @return [Integer] number of claims released
      def release_claims_of(processes)
        return 0 if processes.empty?

        released = SolidQueue::ClaimedExecution.where(process: processes).count
        processes.each(&:deregister)

        released
      end

      # Claims whose process row disappeared without running its callbacks.
      def release_orphaned_claims
        SolidQueue::ClaimedExecution.orphaned.count.tap do |count|
          SolidQueue::ClaimedExecution.orphaned.release_all if count.positive?
        end
      end

      # Two supervisors can share a hostname, e.g. two bin/jobs on one machine, and a pid that still
      # runs here then belongs to the other one. A row with the supervisor's own pid is a
      # predecessor all the same: a restarted container hands its supervisor the pid 1 the previous
      # one had.
      # @param process [SolidQueue::Process]
      # @return [Boolean]
      def still_running?(process)
        return false if process.pid == ::Process.pid

        ::Process.kill(0, process.pid)
        true
      rescue Errno::ESRCH
        false
      rescue Errno::EPERM
        true
      end
    end
  end
end
