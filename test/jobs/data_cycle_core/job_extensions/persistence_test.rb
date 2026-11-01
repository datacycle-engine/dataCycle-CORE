# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module JobExtensions
    class PersistenceTest < DataCycleCore::TestCases::ActiveSupportTestCase
      setup do
        # ImportJob limits concurrency by its first argument (external_system id) with a 15 minute duration
        @uuid = SecureRandom.uuid
        @job = DataCycleCore::ImportJob.new(@uuid)
        @key = @job.concurrency_key
      end

      # Enqueues a job that ends up blocked on the concurrency semaphore. A held semaphore
      # (value 0) forces SolidQueue to create a BlockedExecution instead of a ReadyExecution
      # via the job's +prepare_for_execution+ callback.
      def create_blocked_job(expires_at:, key: @key, arguments: @job.serialize)
        SolidQueue::Semaphore.create!(key:, value: 0, expires_at: 1.hour.from_now) unless SolidQueue::Semaphore.exists?(key:)

        sq_job = create_queue_row(@job, key:, arguments:)

        SolidQueue::BlockedExecution.find_by!(job_id: sq_job.id).tap { |blocked| blocked.update!(expires_at:) }
      end

      # Enqueues a job that successfully acquires the semaphore and therefore becomes *ready*
      # instead of blocked. This is the first job for a concurrency key, i.e. exactly the duplicate
      # a blocked-execution-only lookup cannot see.
      def create_ready_job(key: @key, arguments: @job.serialize)
        create_queue_row(@job, key:, arguments:)
      end

      def create_claimed_job
        claim_queue_row(create_ready_job)
      end

      test 'extend_concurrency_lock refreshes the held semaphore even without a blocked duplicate' do
        # the running job holds the semaphore and has no blocked execution
        semaphore = SolidQueue::Semaphore.create!(key: @key, value: 0, expires_at: 1.hour.ago)

        assert_no_difference -> { SolidQueue::BlockedExecution.count } do
          @job.extend_concurrency_lock
        end

        # the held semaphore must be pushed forward by (about) the concurrency duration
        assert_operator semaphore.reload.expires_at, :>, 10.minutes.from_now
      end

      test 'extend_concurrency_lock also extends a blocked duplicate and its semaphore' do
        semaphore = SolidQueue::Semaphore.create!(key: @key, value: 0, expires_at: 1.hour.ago)
        blocked = create_blocked_job(expires_at: 1.hour.ago)

        @job.extend_concurrency_lock

        assert_operator blocked.reload.expires_at, :>, 10.minutes.from_now
        assert_operator semaphore.reload.expires_at, :>, 10.minutes.from_now
      end

      test 'duplicate_queued_with_args? matches a blocked job with identical arguments' do
        create_blocked_job(expires_at: 1.hour.from_now)

        assert_predicate @job, :duplicate_queued_with_args?
      end

      test 'duplicate_queued_with_args? ignores blocked jobs with different arguments' do
        create_blocked_job(expires_at: 1.hour.from_now)

        # same concurrency key (first arg), but different arguments
        other = DataCycleCore::ImportJob.new(@uuid, 'full')

        assert_equal @key, other.concurrency_key
        assert_not other.duplicate_queued_with_args?
      end

      test 'duplicate_queued_with_args? matches a ready duplicate that holds the semaphore' do
        ready = create_ready_job

        # nothing is blocked here, so a blocked-execution-only lookup would report no duplicate
        assert_predicate ready, :ready?
        assert_empty SolidQueue::BlockedExecution.where(concurrency_key: @key)
        assert_predicate @job, :duplicate_queued_with_args?
      end

      test 'duplicate_queued_with_args? still matches a blocked duplicate whose lock expired' do
        # an expired lock only means concurrency maintenance has not released the job yet;
        # it is still queued and will run, so it is a genuine duplicate
        create_blocked_job(expires_at: 1.hour.ago)

        assert_predicate @job, :duplicate_queued_with_args?
      end

      test 'duplicate_queued_with_args? ignores finished jobs' do
        create_ready_job.update!(finished_at: Time.current)

        assert_not @job.duplicate_queued_with_args?
      end

      test 'duplicate_queued_with_args? ignores jobs with a different concurrency key' do
        create_ready_job(key: "importers/#{SecureRandom.uuid}")

        assert_not @job.duplicate_queued_with_args?
      end

      test 'duplicate_queued_with_args? ignores the job asking about itself' do
        sq_job = create_ready_job
        @job.provider_job_id = sq_job.id

        assert_not @job.duplicate_queued_with_args?
      end

      # a permanently failed job is the only row that outlives its run (preserve_finished_jobs is
      # off), and it must not keep its external system unimportable for good
      test 'duplicate_queued_with_args? ignores a permanently failed job' do
        create_ready_job.failed_with(StandardError.new('boom'))

        assert_not @job.duplicate_queued_with_args?
      end

      # duplicate_queued_with_args? compares against the arguments ActiveJob itself wrote into the
      # row, and builds its operand with ActiveJob's private +serialize_arguments_if_needed+. Neither
      # a renamed method nor a changed serialization would raise in production — the query would
      # simply stop matching and duplicates would queue up again — so pin both sides here.
      test 'the argument comparison is built exactly as ActiveJob stores the arguments' do
        row = create_ready_job
        job = DataCycleCore::WatchListSubscriberNotificationJob.new(row, 'plain', { 'a' => 1 })
        serialized = job.send(:serialize_arguments_if_needed, job.arguments)

        # a record argument becomes a GlobalId: this is what tells two argument lists apart in the
        # query, and it is what the row holds
        assert_equal row.to_global_id.to_s, serialized.first['_aj_globalid']
        assert_equal job.serialize['arguments'], serialized
      end

      test 'duplicate_waiting? leaves the waiting slot behind a running job free and closes it once it is taken' do
        create_claimed_job

        assert_not @job.duplicate_waiting?

        create_blocked_job(expires_at: 1.hour.from_now)

        assert_predicate @job, :duplicate_waiting?
      end

      # it reads what it works on once claimed, so an identical one would only repeat it (#52182)
      test 'duplicate_waiting? sees an identical job that is ready' do
        ready = create_ready_job

        assert_predicate ready, :ready?
        assert_predicate @job, :duplicate_waiting?
      end

      # claimed before the enqueueing transaction commits, it would miss what that transaction wrote;
      # SolidQueue::ReadyExecution.claim selects with FOR UPDATE SKIP LOCKED and passes over it
      test 'duplicate_waiting? holds the identical ready job back from the workers until the enqueueing transaction ends' do
        create_ready_job

        assert_queries_match(/FROM "solid_queue_ready_executions" .+ FOR UPDATE SKIP LOCKED/) do
          assert_predicate @job, :duplicate_waiting?
        end
      end

      # SolidQueue::BlockedExecution.release_one passes over a locked row, so one held back would stay
      # blocked until its concurrency lock expires
      test 'duplicate_waiting? leaves the waiting slot free beside an identical job that is blocked alone' do
        create_blocked_job(expires_at: 1.hour.from_now)

        assert_not @job.duplicate_waiting?
      end

      test 'duplicate_waiting? leaves the waiting slot free beside a job with other arguments' do
        create_ready_job

        other = DataCycleCore::ImportJob.new(@uuid, 'full')

        assert_equal @key, other.concurrency_key
        assert_not other.duplicate_waiting?
      end

      # deferred on purpose: a due job dropped in its favour would be deferred with it
      test 'duplicate_waiting? leaves the waiting slot free beside an identical job scheduled for later' do
        SolidQueue::Job.create!(queue_name: @job.queue_name, class_name: @job.class.name, arguments: @job.serialize, concurrency_key: @key, scheduled_at: 1.hour.from_now)

        assert_not @job.duplicate_waiting?
      end

      # The backlog case: SolidQueue stamps a blocked execution with concurrency_duration.from_now,
      # so on a queue that takes days to drain every blocked row is expired and a lookup on that
      # table finds nothing to deduplicate against.
      test 'duplicate_waiting? still sees a blocked duplicate whose lock expired' do
        create_ready_job
        create_blocked_job(expires_at: 1.hour.ago)

        assert_predicate @job, :duplicate_waiting?
      end

      test 'duplicate_waiting? ignores finished and permanently failed jobs' do
        create_claimed_job
        create_queue_row(@job).update!(finished_at: Time.current)
        create_queue_row(@job).failed_with(StandardError.new('boom'))

        assert_not @job.duplicate_waiting?
      end

      test 'duplicate_waiting? ignores the job asking about itself' do
        create_claimed_job
        @job.provider_job_id = create_queue_row(@job).id

        assert_not @job.duplicate_waiting?
      end

      test 'duplicate_waiting? is false for jobs without a concurrency key' do
        assert_not keyless_job.duplicate_waiting?
      end

      test 'duplicate_pending? sees the running job holding the lock, which duplicate_waiting? tolerates' do
        create_claimed_job

        assert_predicate @job, :duplicate_pending?
        assert_not @job.duplicate_waiting?
      end

      test 'duplicate_pending? ignores arguments, unlike duplicate_queued_with_args?' do
        create_ready_job

        other = DataCycleCore::ImportJob.new(@uuid, 'full')

        assert_equal @key, other.concurrency_key
        assert_not other.duplicate_queued_with_args?
        assert_predicate other, :duplicate_pending?
      end

      test 'duplicate_pending? ignores finished and permanently failed jobs' do
        create_ready_job.update!(finished_at: Time.current)
        create_ready_job.failed_with(StandardError.new('boom'))

        assert_not @job.duplicate_pending?
      end

      test 'duplicate_pending? ignores the job asking about itself' do
        @job.provider_job_id = create_ready_job.id

        assert_not @job.duplicate_pending?
      end

      test 'duplicate_pending? is false for jobs without a concurrency key' do
        assert_not keyless_job.duplicate_pending?
      end

      test 'extend_concurrency_lock only touches the matching concurrency key' do
        other_key = "importers/#{SecureRandom.uuid}"
        other = SolidQueue::Semaphore.create!(key: other_key, value: 0, expires_at: 1.hour.ago)
        SolidQueue::Semaphore.create!(key: @key, value: 0, expires_at: 1.hour.ago)

        @job.extend_concurrency_lock

        assert_operator other.reload.expires_at, :<, Time.current
      end

      # WatchListSubscriberNotificationJob declares no limits_concurrency, so it has no key to lock
      def keyless_job
        DataCycleCore::WatchListSubscriberNotificationJob.new
      end

      test 'extend_concurrency_lock is a no-op for jobs without a concurrency key' do
        job = keyless_job

        assert_nil job.concurrency_key
        assert_nothing_raised { job.extend_concurrency_lock }
      end

      test 'with_extended_concurrency_lock refreshes the lock while the block runs' do
        refreshes = Concurrent::AtomicFixnum.new(0)

        # the refresh runs on its own thread, which in a transactional test cannot see this
        # transaction's rows — so count the calls instead of asserting on the semaphore
        @job.stub(:concurrency_duration, 0.3.seconds) do
          @job.stub(:extend_concurrency_lock, ->(*) { refreshes.increment }) do
            @job.with_extended_concurrency_lock { sleep 0.6 }
          end
        end

        assert_operator refreshes.value, :>=, 1
      end

      test 'with_extended_concurrency_lock returns the block result' do
        assert_equal(:done, @job.with_extended_concurrency_lock { :done })
      end

      test 'with_extended_concurrency_lock lets errors through' do
        assert_raises(RuntimeError) { @job.with_extended_concurrency_lock { raise 'boom' } }
      end

      test 'with_extended_concurrency_lock just yields for jobs without a concurrency key' do
        job = keyless_job

        assert_nil job.concurrency_key
        assert_equal(:done, job.with_extended_concurrency_lock { :done })
      end
    end
  end
end
