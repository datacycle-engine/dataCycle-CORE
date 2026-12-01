# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class DeleteContentsSafeTest < DataCycleCore::TestCases::ActiveSupportTestCase
    DummyUtilityObject = Struct.new(:external_source, :step_name) do
      def step_config(config)
        (config || {}).with_indifferent_access
      end
    end
    RawItem = Struct.new(:dumped) do
      def dump
        dumped
      end
    end

    before(:all) do
      @subject = DataCycleCore::Generic::Common::DeleteContentsSafe
      @local_system = DataCycleCore::ExternalSystem.find_by(identifier: 'local-system')
      @importing_system = DataCycleCore::ExternalSystem.find_by(identifier: 'remote-system')
      @utility_object = DummyUtilityObject.new(@local_system, 'delete_safe')
    end

    # raw_data items respond to #dump → { locale => { path => external_key, 'deleted_at' => time } }
    def raw_for(*keys)
      keys.map { |key| RawItem.new({ de: { 'id' => key, 'deleted_at' => Time.zone.now } }) }
    end

    test 'import_data delegates to ImportFunctions.delete_data' do
      received = {}
      DataCycleCore::Generic::Common::ImportFunctions.stub(:delete_data, ->(**kwargs) { received = kwargs }) do
        @subject.import_data(utility_object: @utility_object, options: { a: 1 })
      end

      assert_equal({ a: 1 }, received[:options])
    end

    test 'load_contents queries including deleted contents' do
      filter = Object.new
      filter.define_singleton_method(:with_deleted) { filter }
      filter.define_singleton_method(:query) { [:result] }

      assert_equal([:result], @subject.load_contents(filter_object: filter))
    end

    test 'process_content cleans up the duplicate and import syncs of a key without content and returns zero when nothing matches' do
      linked = ['duplicate', 'duplicate', 'import'].map { |sync_type| DataCycleCore::ExternalSystemSync.create!(external_system_id: @local_system.id, sync_type:, external_key: 'dcs-orphan', syncable_type: 'DataCycleCore::Thing', syncable_id: SecureRandom.uuid) }
      kept = [[@local_system, 'export', 'dcs-orphan'], [@local_system, 'link', 'dcs-orphan'], [@local_system, 'duplicate', 'dcs-orphan-other'], [@importing_system, 'duplicate', 'dcs-orphan']].map { |system, sync_type, external_key| DataCycleCore::ExternalSystemSync.create!(external_system_id: system.id, sync_type:, external_key:, syncable_type: 'DataCycleCore::Thing', syncable_id: SecureRandom.uuid) }
      options = { import: { external_key_path: 'id' } }

      assert_equal(0, @subject.process_content(utility_object: @utility_object, raw_data: raw_for('dcs-orphan'), locale: :de, options:))
      assert_empty(DataCycleCore::ExternalSystemSync.where(id: linked))
      assert_equal(kept.size, DataCycleCore::ExternalSystemSync.where(id: kept).count)
    end

    test 'process_content deletes the content and removes the other duplicate and import syncs of its key' do
      content = create_content('POI', { name: 'DCS Held', external_key: 'dcs-held', external_source_id: @local_system.id })
      linked = ['duplicate', 'import'].map { |sync_type| DataCycleCore::ExternalSystemSync.create!(external_system_id: @local_system.id, sync_type:, external_key: 'dcs-held', syncable_type: 'DataCycleCore::Thing', syncable_id: SecureRandom.uuid) }
      kept = { @local_system => 'export', @importing_system => 'duplicate' }.map { |system, sync_type| DataCycleCore::ExternalSystemSync.create!(external_system_id: system.id, sync_type:, external_key: 'dcs-held', syncable_type: 'DataCycleCore::Thing', syncable_id: SecureRandom.uuid) }
      options = { import: { external_key_path: 'id' } }

      assert_equal(1, @subject.process_content(utility_object: @utility_object, raw_data: raw_for('dcs-held'), locale: :de, options:))
      assert_nil(DataCycleCore::Thing.find_by(id: content.id))
      assert_empty(DataCycleCore::ExternalSystemSync.where(id: linked))
      assert_equal(kept.size, DataCycleCore::ExternalSystemSync.where(id: kept).count)
    end

    test 'process_content leaves alone only the keys whose content has a template the step skips' do
      skipped = create_content('Artikel', { name: 'DCS Skipped', external_key: 'dcs-skipped', external_source_id: @local_system.id })
      handled = create_content('POI', { name: 'DCS Handled', external_key: 'dcs-handled', external_source_id: @local_system.id })
      skipped_sync, handled_sync = [skipped, handled].map { |content| DataCycleCore::ExternalSystemSync.create!(external_system_id: @local_system.id, sync_type: 'duplicate', external_key: content.external_key, syncable_type: 'DataCycleCore::Thing', syncable_id: SecureRandom.uuid) }
      options = { import: { external_key_path: 'id', template_name: 'POI' } }

      assert_equal(1, @subject.process_content(utility_object: @utility_object, raw_data: raw_for('dcs-skipped', 'dcs-handled'), locale: :de, options:))
      assert(DataCycleCore::Thing.exists?(skipped.id))
      assert(DataCycleCore::ExternalSystemSync.exists?(skipped_sync.id))
      assert_nil(DataCycleCore::Thing.find_by(id: handled.id))
      assert_not(DataCycleCore::ExternalSystemSync.exists?(handled_sync.id))
    end

    test 'process_content removes the syncs of a key only once the source delivers it in no locale' do
      deleted_at = Time.zone.now
      dumps = {
        'dcs-translated' => { de: {}, en: { 'id' => 'dcs-translated', 'deleted_at' => deleted_at } },
        'dcs-all-locales' => { de: { 'deleted_at' => deleted_at }, en: { 'id' => 'dcs-all-locales', 'deleted_at' => deleted_at } },
        'dcs-document' => { 'deleted_at' => deleted_at, de: {}, en: { 'id' => 'dcs-document' } }
      }
      # with a prefix, which the keys still delivered must carry as well
      syncs = dumps.keys.index_with { |key| ['duplicate', 'import'].map { |sync_type| DataCycleCore::ExternalSystemSync.create!(external_system_id: @local_system.id, sync_type:, external_key: "PRE-#{key}", syncable_type: 'DataCycleCore::Thing', syncable_id: SecureRandom.uuid) } }

      @subject.process_content(utility_object: @utility_object, raw_data: dumps.values.map { |dump| RawItem.new(dump) }, locale: :en, options: { import: { external_key_path: 'id', external_key_prefix: 'PRE-' } })

      assert_equal(2, DataCycleCore::ExternalSystemSync.where(id: syncs['dcs-translated']).count)
      assert_empty(DataCycleCore::ExternalSystemSync.where(id: syncs.values_at('dcs-all-locales', 'dcs-document').flatten))
    end

    test 'process_content applies the external_key_prefix when matching' do
      options = { import: { external_key_path: 'id', external_key_prefix: 'PRE-' } }

      assert_equal(0, @subject.process_content(utility_object: @utility_object, raw_data: raw_for('dcs-none'), locale: :de, options:))
    end

    test 'process_content deletes a matching single-locale content and counts it as deleted' do
      create_content('POI', { name: 'DCS One', external_key: 'dcs-1', external_source_id: @local_system.id })
      options = { import: { external_key_path: 'id', template_name: 'POI' } }
      events = []

      ActiveSupport::Notifications.subscribed(->(_name, _s, _f, _id, payload) { events << payload }, DataCycleCore::Generic::Common::ImportCounters::EVENTS[:deleted]) do
        assert_equal(1, @subject.process_content(utility_object: @utility_object, raw_data: raw_for('dcs-1'), locale: :de, options:))
      end

      assert_equal(1, events.size)
      assert_equal(@local_system, events.first[:external_system])
      assert_equal('delete_safe', events.first[:step_name])
      assert_equal('POI', events.first[:template_name])
    end

    test 'process_content hands a single-locale content over to another importer instead of deleting it' do
      content = create_content('POI', { name: 'DCS Three', external_key: 'dcs-3', external_source_id: @local_system.id })
      DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system: @importing_system, external_key: 'dcs-3-import', sync_type: 'import')
      options = { import: { external_key_path: 'id' } }
      events = []

      ActiveSupport::Notifications.subscribed(->(_name, _s, _f, _id, payload) { events << payload }, DataCycleCore::Generic::Common::ImportCounters::EVENTS[:deleted]) do
        @subject.process_content(utility_object: @utility_object, raw_data: raw_for('dcs-3'), locale: :de, options:)
      end

      assert_equal([@importing_system.id, 'dcs-3-import'], [content.reload.external_source_id, content.external_key])
      assert_empty(events)
    end

    test 'process_content deletes only the translation of a content in several locales and hands nothing over' do
      content = create_content('POI', { name: 'DCS Four', external_key: 'dcs-4', external_source_id: @local_system.id })
      I18n.with_locale(:en) { update_content(content, { name: 'DCS Four' }) }
      DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system: @importing_system, external_key: 'dcs-4-import', sync_type: 'import')
      options = { import: { external_key_path: 'id' } }

      @subject.process_content(utility_object: @utility_object, raw_data: raw_for('dcs-4'), locale: :de, options:)

      assert_equal([:en], content.reload.available_locales)
      assert_equal([@local_system.id, 'dcs-4'], [content.external_source_id, content.external_key])
    end

    test 'process_content hands a content over to its import sync and clears its mongo document' do
      content = create_content('POI', { name: 'DCS Handover', external_key: 'dcs-handover', external_source_id: @local_system.id, dc_mongo_collection: 'places', dc_mongo_key: 'doc-1' })
      DataCycleCore::ExternalSystemSync.create!(external_system_id: @importing_system.id, sync_type: 'import', external_key: 'dcs-handover-import', syncable: content)
      options = { import: { external_key_path: 'id' } }

      @subject.process_content(utility_object: @utility_object, raw_data: raw_for('dcs-handover'), locale: :de, options:)

      assert_equal(@importing_system.id, content.reload.external_source_id)
      assert_nil(content.dc_mongo_key)
    end

    test 'process_content keeps the primary system and its mongo document when another content holds the import key' do
      content = create_content('POI', { name: 'DCS Taken', external_key: 'dcs-taken', external_source_id: @local_system.id, dc_mongo_collection: 'places', dc_mongo_key: 'doc-1' })
      create_content('POI', { name: 'DCS Taken Holder', external_key: 'dcs-taken-import', external_source_id: @importing_system.id })
      DataCycleCore::ExternalSystemSync.create!(external_system_id: @importing_system.id, sync_type: 'import', external_key: 'dcs-taken-import', syncable: content)
      options = { import: { external_key_path: 'id' } }

      @subject.process_content(utility_object: @utility_object, raw_data: raw_for('dcs-taken'), locale: :de, options:)

      assert_equal(@local_system.id, content.reload.external_source_id)
      assert_equal('doc-1', content.dc_mongo_key)
    end

    test 'process_content deletes instead of handing over when delete_all_duplicates is set' do
      content = create_content('POI', { name: 'DCS Two', external_key: 'dcs-2', external_source_id: @local_system.id })
      DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system: @importing_system, external_key: 'dcs-2-import', sync_type: 'import')
      options = { import: { external_key_path: 'id', delete_all_duplicates: true } }

      assert_equal(1, @subject.process_content(utility_object: @utility_object, raw_data: raw_for('dcs-2'), locale: :de, options:))
      assert_nil(DataCycleCore::Thing.find_by(id: content.id))
    end

    test 'process_content refreshes the contents that lost a sync and keeps the opt-out for the ones linking them' do
      content = create_content('POI', { name: 'DCS Refresh', external_key: 'dcs-refresh', external_source_id: @local_system.id })
      changed = create_content('POI', { name: 'DCS Changed', external_key: 'dcs-changed', external_source_id: @importing_system.id })
      changed.update_columns(cache_valid_since: 1.day.ago)
      [content, changed].each { |syncable| DataCycleCore::ExternalSystemSync.create!(external_system_id: @local_system.id, sync_type: 'duplicate', external_key: 'dcs-refresh', syncable:) }
      options = { import: { external_key_path: 'id', invalidate_related_cache: false } }
      fan_outs = []

      DataCycleCore.stub(:webhooks, [@local_system.name, @importing_system.name]) do
        DataCycleCore::Content::RelatedWebhooks.stub(:fan_out, ->(scope, **kwargs) { fan_outs << [scope.pluck(:id), kwargs] }) do
          assert_equal(1, @subject.process_content(utility_object: @utility_object, raw_data: raw_for('dcs-refresh'), locale: :de, options:))
        end
      end

      assert_equal([[[changed.id], { invalidate_related_cache: false, system_names: [@importing_system.name] }]], fan_outs)
      assert_operator(changed.reload.cache_valid_since, :>, 1.minute.ago)
    end

    test 'process_content passes the opt-out from related cache invalidation on to the handover' do
      content = create_content('POI', { name: 'DCS Opt-out', external_key: 'dcs-opt-out', external_source_id: @local_system.id })
      DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system: @importing_system, external_key: 'dcs-opt-out-import', sync_type: 'import')
      # without a content rendering it, the handover enqueues nothing that could carry the opt-out
      create_content('Tour', { name: 'DCS Opt-out Tour', waypoint: [content.id] })
      options = { import: { external_key_path: 'id', invalidate_related_cache: false } }
      enqueued = []

      DataCycleCore::Content::RelatedWebhooks.stub(:enqueue, ->(ids, _system_names, **kwargs) { enqueued << [ids, kwargs[:invalidate]] }) do
        @subject.process_content(utility_object: @utility_object, raw_data: raw_for('dcs-opt-out'), locale: :de, options:)
      end

      # a delete enqueues invalidate: false as well
      assert_equal([@importing_system.id, 'dcs-opt-out-import'], [content.reload.external_source_id, content.external_key])
      assert_equal([[content.id, false]], enqueued)
    end
  end
end
