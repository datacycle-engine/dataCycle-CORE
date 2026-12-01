# frozen_string_literal: true

require 'test_helper'
require 'helpers/auto_geocode_test_helper'

module DataCycleCore
  class AutoGeocodeLifecycleTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include DataCycleCore::AutoGeocodeTestHelper

    # minimal host to exercise the post-save hook in isolation (without booting the whole Thing save
    # lifecycle). The hook's decision (#queue_geocoding?) is an instance method, so #build_hook_host
    # stubs it per-instance via a singleton method (which overrides the prepended module).
    class HookHost
      attr_accessor :id, :previous_datahash_changes

      def embedded?
        false
      end

      # base implementation the prepended module calls via `super`
      def after_save_data_hash(_options)
      end

      prepend DataCycleCore::Feature::DataHash::AutoGeocode
    end

    # --- queue_geocoding? decision ---------------------------------------------------------

    test 'queues geocoding when the address changed and no coordinates exist yet' do
      content = create_content(GEOCODE_TEMPLATE, { name: 'Restaurant A', address: ADDRESS })

      assert content.queue_geocoding?(['address'])
    end

    test 'does not queue geocoding when coordinates already exist' do
      content = create_content(GEOCODE_TEMPLATE, { name: 'Restaurant B', address: ADDRESS, location: sample_point })

      assert_not content.queue_geocoding?(['address'])
    end

    test 'does not queue geocoding when the address did not change' do
      content = create_content(GEOCODE_TEMPLATE, { name: 'Restaurant C', address: ADDRESS })

      assert_not content.queue_geocoding?(['name'])
    end

    test 'queues geocoding when auto-geocoded coordinates lose the address they came from' do
      create_geocoded_concept
      content = create_content(GEOCODE_TEMPLATE, { name: 'Restaurant Centroid Now', address: ADDRESS_WITHOUT_HOUSE_NUMBER, location: sample_point })
      own_content(content)

      assert content.queue_geocoding?(['address']), 'the job clears coordinates its address can no longer produce'
    end

    test 'does not queue geocoding for an address that yields no meaningful position' do
      content = create_content(GEOCODE_TEMPLATE, { name: 'Restaurant Imprecise', address: ADDRESS_WITHOUT_HOUSE_NUMBER })

      assert_not content.queue_geocoding?(['address']),
                 'an address the geocoder could only answer with a street/village centroid must not even be queued'
    end

    # --- background job --------------------------------------------------------------------

    test 'AutoGeocodeThingJob geocodes the given content' do
      content = create_content(GEOCODE_TEMPLATE, { name: 'Restaurant H', address: ADDRESS })

      stub_geocode_address(sample_point) do
        DataCycleCore::AutoGeocodeThingJob.perform_now(content.id)
      end

      assert_predicate content.reload.location, :present?
    end

    test 'AutoGeocodeThingJob is a no-op for a missing content id' do
      assert_nothing_raised do
        DataCycleCore::AutoGeocodeThingJob.perform_now('00000000-0000-0000-0000-000000000000')
      end
    end

    test 'AutoGeocodeThingJob asks no provider for a content of an excluded external source, e.g. one queued before the listing' do
      content = imported_content('Restaurant Excluded Source', 'remote-system')

      with_excluded_external_sources(['remote-system']) do
        stub_geocode_address(-> { flunk 'the provider was asked for a content its excluded external source geocodes' }) do
          DataCycleCore::AutoGeocodeThingJob.perform_now(content.id)
        end
      end

      assert_nil content.reload.location
    end

    # UniqueApplicationJob#abort_if_queued keys off concurrency_key, so without limits_concurrency
    # the per-content deduplication this feature relies on silently does nothing
    test 'AutoGeocodeThingJob limits concurrency per content id' do
      job = DataCycleCore::AutoGeocodeThingJob.new('thing-1')

      assert_equal 'DataCycleCore::AutoGeocodeThingJob/thing-1', job.concurrency_key
      assert_not_equal job.concurrency_key, DataCycleCore::AutoGeocodeThingJob.new('thing-2').concurrency_key
    end

    # --- post-save hook --------------------------------------------------------------------

    test 'post-save hook enqueues the job (with the content id) when geocoding is needed' do
      host = build_hook_host(id: 'thing-1', changes: { 'address' => [] }, queue: true)

      enqueued = capture_perform_later { host.after_save_data_hash(nil) }

      assert_equal [['thing-1']], enqueued
    end

    test 'post-save hook does not enqueue when geocoding is not needed' do
      host = build_hook_host(id: 'thing-1', changes: {}, queue: false)

      enqueued = capture_perform_later { host.after_save_data_hash(nil) }

      assert_empty enqueued
    end

    test 'integration: a real save of a geocodable content fires the feature.data_hash_module hook prepended into the content lifecycleand enqueues the job' do
      ensure_hook_prepended

      content = nil
      enqueued = capture_perform_later do
        content = create_content(GEOCODE_TEMPLATE, { name: 'Hook Integration', address: ADDRESS })
      end

      assert_includes enqueued.map(&:first), content.id
    end

    test 'integration: an import-style save (new_content, no history) enqueues the job exactly once' do
      ensure_hook_prepended

      content = DataCycleCore::Thing.new(thing_template: DataCycleCore::ThingTemplate.find_by(template_name: GEOCODE_TEMPLATE))
      content.save!

      enqueued = capture_perform_later do
        content.set_data_hash(
          data_hash: { 'name' => 'Imported POI', 'address' => ADDRESS },
          new_content: true,
          prevent_history: true,
          update_search_all: true
        )
      end

      assert_includes content.previous_datahash_changes.keys, 'address',
                      'the watched address key must show up in the diff of a fresh import'
      assert_equal [[content.id]], enqueued
    end

    test 'integration: an import-style save with an imprecise address enqueues nothing' do
      ensure_hook_prepended

      content = DataCycleCore::Thing.new(thing_template: DataCycleCore::ThingTemplate.find_by(template_name: GEOCODE_TEMPLATE))
      content.save!

      enqueued = capture_perform_later do
        content.set_data_hash(
          data_hash: { 'name' => 'Imported POI without house number', 'address' => ADDRESS_WITHOUT_HOUSE_NUMBER },
          new_content: true,
          prevent_history: true,
          update_search_all: true
        )
      end

      assert_empty enqueued
    end

    test 'integration: an import from an excluded external source enqueues nothing' do
      ensure_hook_prepended

      external_system = DataCycleCore::ExternalSystem.find_by(identifier: 'remote-system')
      content = DataCycleCore::Thing.new(
        thing_template: DataCycleCore::ThingTemplate.find_by(template_name: GEOCODE_TEMPLATE),
        external_source_id: external_system.id,
        external_key: 'imported-from-an-excluded-source'
      )
      content.save!

      enqueued = with_excluded_external_sources(['remote-system']) do
        capture_perform_later do
          content.set_data_hash(
            data_hash: { 'name' => 'Imported POI from an excluded source', 'address' => ADDRESS },
            new_content: true,
            prevent_history: true,
            update_search_all: true
          )
        end
      end

      assert_empty enqueued, 'the source geocodes it, and the coordinates arrive with its next sync'
    end

    private

    # builds a HookHost with its decision (#queue_geocoding?) stubbed via a singleton method, which
    # overrides the prepended module - so the hook can be tested without a real Thing
    def build_hook_host(id:, changes:, queue: false)
      host = HookHost.new
      host.id = id
      host.previous_datahash_changes = changes
      host.define_singleton_method(:queue_geocoding?) { |_changed| queue }
      host
    end
  end
end
