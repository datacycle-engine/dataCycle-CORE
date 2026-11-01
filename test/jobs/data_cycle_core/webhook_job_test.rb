# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class WebhookJobTest < DataCycleCore::TestCases::ActiveSupportTestCase
    class FakeWebhookItem
      WEBHOOK_ACCESSORS = [:foo].freeze
      attr_accessor :foo, :original_id

      def self.find_by(id:)
        _ = id
        new
      end
    end

    def sync_double
      sync = Object.new
      updates = []
      sync.define_singleton_method(:update) { |**attrs| updates << attrs }
      sync.define_singleton_method(:updates) { updates }
      sync.define_singleton_method(:data) { {} }
      sync
    end

    def utility_double(action: :update, discard: true, remove_syncs: false, filter_checked: false, allowed: false)
      external_system = Object.new
      external_system.define_singleton_method(:name) { 'Webhook System' }
      external_system.define_singleton_method(:remove_external_system_syncs_on_delete?) { remove_syncs }

      asks = []
      utility = Object.new
      utility.define_singleton_method(:external_system) { external_system }
      utility.define_singleton_method(:action) { action }
      utility.define_singleton_method(:endpoint_method) { 'POST' }
      utility.define_singleton_method(:discard_job_on_failure?) { discard }
      utility.define_singleton_method(:filter_checked?) { filter_checked }
      utility.define_singleton_method(:allowed?) do |_data|
        asks << :allowed?
        allowed
      end
      utility.define_singleton_method(:asks) { asks }
      utility.define_singleton_method(:send_request) { |_data| :response }
      utility
    end

    def data_double(sync:)
      data = Object.new
      data.define_singleton_method(:external_system_sync_by_system) do |external_system:|
        _ = external_system
        sync
      end
      data.define_singleton_method(:id) { 'data-1' }
      data
    end

    def build_job(args = { data_object: { id: 1 }, external_system_id: 'es', action: :update })
      DataCycleCore::WebhookJob.new(args)
    end

    test 'concurrency key is derived from the arguments' do
      job = build_job

      assert_equal 'DataCycleCore::WebhookJob/1/es', job.concurrency_key
    end

    test 'the concurrency key names the endpoint a delivery writes to' do
      job = build_job({ data_object: { id: 1 }, external_system_id: 'es', action: :update, endpoint_method: :update_request, type: :licenses, path: '/api/v1/licenses' })

      assert_equal 'DataCycleCore::WebhookJob/1/es/update_request/licenses//api/v1/licenses', job.concurrency_key
    end

    test 'deliveries differing only in action share a key' do
      base = { data_object: { id: 1 }, external_system_id: 'es' }
      keys = [:create, :update, :delete].map { |action| build_job(base.merge(action:)).concurrency_key }

      assert_equal 1, keys.uniq.size
    end

    # A status poll follows up on the push that spawned it, and a media archive update sends
    # /api/v1/photographers and /api/v1/licenses for the same content - deliveries a content and
    # system key holds to be one and the same.
    test 'deliveries differing only in endpoint_method, type or path keep separate keys' do
      base = { data_object: { id: 1 }, external_system_id: 'es', action: :update }
      keys = [
        base.merge(endpoint_method: :update_request),
        base.merge(endpoint_method: :job_status_request),
        base.merge(type: :photographers, path: '/api/v1/photographers'),
        base.merge(type: :licenses, path: '/api/v1/licenses')
      ].map { |args| build_job(args).concurrency_key }

      assert_equal keys.size, keys.uniq.size
    end

    test 'a delivery is dropped once one is running and one is already waiting' do
      args = { data_object: { id: SecureRandom.uuid }, external_system_id: 'es', action: :update, endpoint_method: :update_request }
      job = build_job(args)

      create_queue_row(job)

      assert DataCycleCore::WebhookJob.perform_later(**args)

      create_queue_row(job)

      assert_not DataCycleCore::WebhookJob.perform_later(**args)
      assert_equal 2, SolidQueue::Job.where(concurrency_key: job.concurrency_key).count
    end

    test 'a delivery of another action is enqueued behind a running and a waiting one' do
      base = { data_object: { id: SecureRandom.uuid }, external_system_id: 'es' }

      create_queue_row(build_job(base.merge(action: :create)))
      create_queue_row(build_job(base.merge(action: :update)))

      assert DataCycleCore::WebhookJob.perform_later(**base, action: :delete)
    end

    test 'a delivery waiting behind a ready one is not released once the default control period lapses' do
      base = { data_object: { id: SecureRandom.uuid }, external_system_id: 'es' }
      create_queue_row(build_job(base.merge(action: :create)))
      update = create_queue_row(build_job(base.merge(action: :update)))

      travel(SolidQueue.default_concurrency_control_period + 1.minute) do
        # the sweep SolidQueue::Dispatcher::Maintenance runs every concurrency_maintenance_interval
        SolidQueue::Semaphore.expired.delete_all
        SolidQueue::BlockedExecution.unblock(10)
      end

      assert_predicate update.reload, :blocked?
    end

    test 'discard_on_failure delegates to the utility object' do
      job = build_job
      job.instance_variable_set(:@utility_object, utility_double(discard: true))

      assert_predicate job, :discard_on_failure?
    end

    test 'perform sends the request through the utility object' do
      job = build_job
      job.instance_variable_set(:@utility_object, utility_double)
      job.instance_variable_set(:@data, data_double(sync: sync_double))

      job.perform

      assert_equal :response, job.response
    end

    test 'init_external_sync marks the sync as pending and instruments the start' do
      job = build_job
      sync = sync_double
      job.instance_variable_set(:@utility_object, utility_double)
      job.instance_variable_set(:@data, data_double(sync:))

      job.init_external_sync

      assert_equal 'pending', sync.updates.first[:status]
    end

    test 'success_external_sync marks the sync as successful' do
      job = build_job
      sync = sync_double
      job.instance_variable_set(:@utility_object, utility_double)
      job.instance_variable_set(:@external_sync, sync)
      job.instance_variable_set(:@start_time, Time.zone.now)

      job.success_external_sync

      assert_equal 'success', sync.updates.first[:status]
    end

    test 'success_delete flags duplicates for delete actions' do
      job = build_job
      sync = sync_double
      job.instance_variable_set(:@utility_object, utility_double(action: :delete))
      job.instance_variable_set(:@external_sync, sync)

      job.success_delete

      assert_equal 'duplicate', sync.updates.first[:sync_type]
    end

    test 'success_delete does nothing for non-delete actions' do
      job = build_job
      sync = sync_double
      job.instance_variable_set(:@utility_object, utility_double(action: :update))
      job.instance_variable_set(:@external_sync, sync)

      job.success_delete

      assert_empty sync.updates
    end

    def thing_like_data
      data = Object.new
      data.define_singleton_method(:external_system_syncs) { [] }
      data
    end

    def stub_sync_cleanup(&)
      calls = []
      cleanup = Object.new
      cleanup.define_singleton_method(:call) { calls << :called }
      DataCycleCore::Export::SyncCleanup.stub(:new, ->(**_kwargs) { cleanup }, &)
      calls
    end

    test 'success_delete removes syncs when configured and the response is not a failure' do
      job = build_job
      job.instance_variable_set(:@utility_object, utility_double(action: :delete, remove_syncs: true))
      job.instance_variable_set(:@data, thing_like_data)
      job.instance_variable_set(:@response, { 'job_status' => 'success' })

      calls = stub_sync_cleanup { job.success_delete }

      assert_equal [:called], calls
    end

    test 'success_delete keeps the duplicate fallback when the delete response failed' do
      job = build_job
      sync = sync_double
      job.instance_variable_set(:@utility_object, utility_double(action: :delete, remove_syncs: true))
      job.instance_variable_set(:@data, thing_like_data)
      job.instance_variable_set(:@external_sync, sync)
      job.instance_variable_set(:@response, { 'job_status' => 'failed' })

      calls = stub_sync_cleanup { job.success_delete }

      assert_empty calls
      assert_equal 'duplicate', sync.updates.first[:sync_type]
    end

    test 'success_delete keeps the duplicate fallback when data is not a thing' do
      job = build_job
      sync = sync_double
      job.instance_variable_set(:@utility_object, utility_double(action: :delete, remove_syncs: true))
      job.instance_variable_set(:@data, Object.new) # OpenStruct fallback: no external_system_syncs
      job.instance_variable_set(:@external_sync, sync)
      job.instance_variable_set(:@response, { 'job_status' => 'success' })

      job.success_delete

      assert_equal 'duplicate', sync.updates.first[:sync_type]
    end

    test 'error_external_sync records the error and exception data' do
      job = build_job
      sync = sync_double
      job.instance_variable_set(:@utility_object, utility_double)
      job.instance_variable_set(:@external_sync, sync)
      job.last_error = StandardError.new('kaputt')

      job.error_external_sync

      assert_equal 'error', sync.updates.first[:status]
    end

    test 'failure_external_sync records the failure and exception data' do
      job = build_job
      sync = sync_double
      error = StandardError.new('kaputt')
      error.set_backtrace(['a.rb:1', 'b.rb:2'])
      job.instance_variable_set(:@utility_object, utility_double)
      job.instance_variable_set(:@external_sync, sync)
      job.last_error = error

      job.failure_external_sync

      assert_equal 'failure', sync.updates.first[:status]
    end

    test 'initialize_context aborts for blank arguments' do
      job = DataCycleCore::WebhookJob.new

      assert_throws(:abort) { job.initialize_context }
    end

    test 'initialize_context builds the data item and utility object' do
      args = { data_object: { klass: nil, id: 1, webhook_data: { x: 1 }, original_id: 5 }, action: :delete, external_system_id: 'es' }
      job = DataCycleCore::WebhookJob.new(args)
      utility = utility_double(action: :delete)

      DataCycleCore::Export::PushObject.stub(:new, utility) do
        job.initialize_context
      end

      assert_equal utility, job.utility_object
      assert_equal 5, job.data.original_id
    end

    test 'initialize_context aborts on a missing attribute error' do
      args = { data_object: { klass: nil, id: 1 }, action: :delete }
      job = DataCycleCore::WebhookJob.new(args)

      DataCycleCore::Export::PushObject.stub(:new, ->(**_kwargs) { raise ActiveModel::MissingAttributeError, 'missing' }) do
        assert_throws(:abort) { job.initialize_context }
      end
    end

    test 'parse_data_item aborts when the item is missing for create or update actions' do
      job = DataCycleCore::WebhookJob.new({ data_object: { klass: nil, id: 1 }, action: :create })

      assert_throws(:abort) { job.send(:parse_data_item, { klass: nil, id: 1 }) }
    end

    test 'parse_data_item assigns webhook accessors when the class defines them' do
      job = DataCycleCore::WebhookJob.new({ data_object: {}, action: :update })

      item = job.send(:parse_data_item, { klass: 'DataCycleCore::WebhookJobTest::FakeWebhookItem', id: 1, foo: 'bar' })

      assert_equal 'bar', item.foo
    end

    test 'check_filter aborts when the webhook is neither pre-checked nor allowed' do
      job = build_job
      job.instance_variable_set(:@utility_object, utility_double)
      job.instance_variable_set(:@data, data_double(sync: sync_double))

      assert_throws(:abort) { job.check_filter }
    end

    # An update's verdict does not travel with the job - DataCycleCore::Export::PushObject#allowed? says
    # why - so the worker asks the filter again, on the content #initialize_context re-read.
    test 'check_filter asks the filter again and lets a content still in scope through' do
      job = build_job
      utility = utility_double(allowed: true)
      job.instance_variable_set(:@utility_object, utility)
      job.instance_variable_set(:@data, data_double(sync: sync_double))

      job.check_filter

      assert_equal [:allowed?], utility.asks
    end

    # A delete's content is gone by the time the worker runs, so the filter has nothing left to ask and
    # the verdict taken before the enqueue is the only one there is.
    test 'check_filter takes a verdict that travelled with the job rather than asking again' do
      job = build_job
      utility = utility_double(action: :delete, filter_checked: true)
      job.instance_variable_set(:@utility_object, utility)
      job.instance_variable_set(:@data, data_double(sync: sync_double))

      job.check_filter

      assert_empty utility.asks
    end
  end
end
