# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class JobRecoveryTest < DataCycleCore::TestCases::ActiveSupportTestCase
    setup do
      @dead = register_process(heartbeat: (SolidQueue.process_alive_threshold + 1.minute).ago)
      @live = register_process
    end

    def register_process(heartbeat: nil, hostname: 'test-host', pid: rand(10_000..99_999))
      SolidQueue::Process.register(kind: 'Worker', name: "worker-#{SecureRandom.hex(6)}", pid:, hostname:)
        .tap { |process| process.update_column(:last_heartbeat_at, heartbeat) if heartbeat }
    end

    # A job that acquired its concurrency lock on enqueue and is waiting to be picked up. Each job
    # gets its own queue so that +claim+ can address it unambiguously.
    def create_ready_job
      job = DataCycleCore::ImportJob.new(SecureRandom.uuid)

      SolidQueue::Job.create!(queue_name: "queue-#{SecureRandom.hex(6)}", class_name: job.class.name, arguments: job.serialize, concurrency_key: "importers/#{SecureRandom.uuid}")
    end

    def claim(job, process)
      SolidQueue::ReadyExecution.claim([job.queue_name], 1, process.id)
      job
    end

    def supervisor
      @supervisor ||= SolidQueue::Supervisor.new(SolidQueue::Configuration.new)
    end

    def start_supervisor
      SolidQueue::Supervisor.lifecycle_hooks[:start].each { |hook| hook.call(supervisor) }
    end

    # Linux hands out pids in sequence, so this one stays free until the counter wraps around.
    def exited_pid
      ::Process.spawn('true').tap { |pid| ::Process.wait(pid) }
    end

    test 'releases the claims of a process that stopped heartbeating' do
      job = claim(create_ready_job, @dead)

      assert_predicate job, :claimed?

      DataCycleCore::JobRecovery.unlock

      assert_predicate job.reload, :ready?
      assert_not SolidQueue::Process.exists?(@dead.id)
    end

    test 'leaves a running worker and its claim untouched' do
      job = claim(create_ready_job, @live)

      DataCycleCore::JobRecovery.unlock

      assert_predicate job.reload, :claimed?
      assert SolidQueue::Process.exists?(@live.id)
    end

    test 'leaves a job SolidQueue already failed for a lost process failed' do
      job = claim(create_ready_job, @dead)
      @dead.prune

      assert_equal 'SolidQueue::Processes::ProcessPrunedError', job.reload.failed_execution.exception_class

      DataCycleCore::JobRecovery.unlock

      assert_predicate job.reload, :failed?
    end

    test 'releases claims whose process row disappeared without callbacks' do
      job = claim(create_ready_job, @live)
      SolidQueue::Process.where(id: @live.id).delete_all

      assert_predicate job, :claimed?

      DataCycleCore::JobRecovery.unlock

      assert_predicate job.reload, :ready?
    end

    test 'reports what it did per step' do
      claim(create_ready_job, @dead)
      claim(create_ready_job, @live)
      SolidQueue::Process.where(id: @live.id).delete_all

      assert_equal({ released_from_dead_processes: 1, released_orphaned_claims: 1 }, DataCycleCore::JobRecovery.unlock)
    end

    test 'is idempotent' do
      claim(create_ready_job, @dead)

      DataCycleCore::JobRecovery.unlock

      assert_equal({ released_from_dead_processes: 0, released_orphaned_claims: 0 }, DataCycleCore::JobRecovery.unlock)
    end

    test 'a starting supervisor releases the claims of workers that died before it' do
      job = claim(create_ready_job, @dead)

      start_supervisor

      assert_predicate job.reload, :ready?
    end

    test "a starting supervisor releases its container's previous run, however recent the heartbeat" do
      job = claim(create_ready_job, register_process(hostname: supervisor.hostname, pid: exited_pid))

      start_supervisor

      assert_predicate job.reload, :ready?
    end

    test "treats a predecessor with the supervisor's own pid as gone" do
      job = claim(create_ready_job, register_process(hostname: supervisor.hostname, pid: ::Process.pid))

      assert_equal 1, DataCycleCore::JobRecovery.release_claims_of_previous_run(supervisor)
      assert_predicate job.reload, :ready?
    end

    test 'leaves the live workers of another host untouched' do
      job = claim(create_ready_job, @live)

      assert_equal 0, DataCycleCore::JobRecovery.release_claims_of_previous_run(supervisor)
      assert_predicate job.reload, :claimed?
    end

    test 'leaves a process still running on the same host untouched' do
      job = claim(create_ready_job, register_process(hostname: supervisor.hostname, pid: ::Process.ppid))

      assert_equal 0, DataCycleCore::JobRecovery.release_claims_of_previous_run(supervisor)
      assert_predicate job.reload, :claimed?
    end

    test 'finds the job tables of a migrated database' do
      assert_predicate DataCycleCore::JobRecovery, :tables_exist?
    end

    test 'reports no job tables when there is nothing to connect to' do
      SolidQueue::Job.stub(:table_exists?, ->(*) { raise ActiveRecord::NoDatabaseError }) do
        assert_not_predicate DataCycleCore::JobRecovery, :tables_exist?
      end
    end
  end
end
