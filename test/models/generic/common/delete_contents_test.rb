# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class DeleteContentsTest < DataCycleCore::TestCases::ActiveSupportTestCase
    DummyUtilityObject = Struct.new(:external_source, :last_successful_try, :steps_successful, :mode, :step_name) do
      def source_steps_successful?
        steps_successful
      end

      def step_config(config)
        (config || {}).with_indifferent_access
      end
    end

    before(:all) do
      @subject = DataCycleCore::Generic::Common::DeleteContents
      @local_system = DataCycleCore::ExternalSystem.find_by(identifier: 'local-system')
      @other_system = DataCycleCore::ExternalSystem.find_by(identifier: 'remote-system')
      @utility_object = DummyUtilityObject.new(@local_system, Time.zone.now, true, nil, 'delete')
    end

    test 'import_data delegates to ImportFunctions with full mode' do
      utility_object = DummyUtilityObject.new(@local_system, nil, true)
      received = {}
      DataCycleCore::Generic::Common::ImportFunctions.stub(:import_contents, ->(**kwargs) { received = kwargs }) do
        @subject.import_data(utility_object:, options: { a: 1 })
      end

      assert_equal(:full, utility_object.mode)
      assert_equal({ a: 1 }, received[:options])
    end

    test 'load_contents drops the deleted/archived scopes and queries' do
      filter = Object.new
      filter.define_singleton_method(:except) { |*_a| filter }
      filter.define_singleton_method(:with_locale) { filter }
      filter.define_singleton_method(:query) { [:result] }

      assert_equal([:result], @subject.load_contents(filter_object: filter))
    end

    test 'process_content raises when source steps were not successful' do
      utility_object = DummyUtilityObject.new(@local_system, nil, false)

      error = assert_raises(RuntimeError) do
        @subject.process_content(utility_object:, raw_data: {}, locale: :de, options: {})
      end
      assert_match('Delete canceled', error.message)
    end

    test 'process_content raises when there is no recent successful download before the delete deadline' do
      utility_object = DummyUtilityObject.new(@local_system, nil, true)
      options = { import: { last_successful_try: 'Time.zone.now', external_key_path: 'id' } }

      error = assert_raises(RuntimeError) do
        @subject.process_content(utility_object:, raw_data: { 'id' => 'x' }, locale: :de, options:)
      end
      assert_match('No recent successful download', error.message)
    end

    test 'process_content raises when no external id is found in raw data' do
      options = { import: { external_key_path: 'id' } }

      error = assert_raises(RuntimeError) do
        @subject.process_content(utility_object: @utility_object, raw_data: {}, locale: :de, options:)
      end
      assert_match('No external id found', error.message)
    end

    test 'process_content destroys the duplicate and import syncs of the key when no content matches' do
      linked = ['duplicate', 'duplicate', 'import'].map { |sync_type| DataCycleCore::ExternalSystemSync.create!(external_system_id: @local_system.id, sync_type:, external_key: 'dc-del-orphan', syncable_type: 'DataCycleCore::Thing', syncable_id: SecureRandom.uuid) }
      kept = [[@local_system, 'export', 'dc-del-orphan'], [@local_system, 'link', 'dc-del-orphan'], [@local_system, 'duplicate', 'dc-del-orphan-other'], [@other_system, 'duplicate', 'dc-del-orphan']].map { |system, sync_type, external_key| DataCycleCore::ExternalSystemSync.create!(external_system_id: system.id, sync_type:, external_key:, syncable_type: 'DataCycleCore::Thing', syncable_id: SecureRandom.uuid) }
      options = { import: { external_key_path: 'id' } }

      @subject.process_content(utility_object: @utility_object, raw_data: { 'id' => 'dc-del-orphan' }, locale: :de, options:)

      assert_empty(DataCycleCore::ExternalSystemSync.where(id: linked))
      assert_equal(kept.size, DataCycleCore::ExternalSystemSync.where(id: kept).count)
    end

    test 'process_content hands the content over and destroys the other duplicate and import syncs of its key' do
      content = create_content('POI', { name: 'DC Del Held', external_key: 'dc-del-held', external_source_id: @local_system.id })
      DataCycleCore::ExternalSystemSync.create!(external_system_id: @other_system.id, sync_type: 'import', external_key: 'dc-del-held-import', syncable: content)
      linked = ['duplicate', 'import'].map { |sync_type| DataCycleCore::ExternalSystemSync.create!(external_system_id: @local_system.id, sync_type:, external_key: 'dc-del-held', syncable_type: 'DataCycleCore::Thing', syncable_id: SecureRandom.uuid) }
      kept = { @local_system => 'export', @other_system => 'duplicate' }.map { |system, sync_type| DataCycleCore::ExternalSystemSync.create!(external_system_id: system.id, sync_type:, external_key: 'dc-del-held', syncable_type: 'DataCycleCore::Thing', syncable_id: SecureRandom.uuid) }
      options = { import: { external_key_path: 'id' } }

      @subject.process_content(utility_object: @utility_object, raw_data: { 'id' => 'dc-del-held' }, locale: :de, options:)

      assert_equal([@other_system.id, 'dc-del-held-import'], [content.reload.external_source_id, content.external_key])
      assert_empty(DataCycleCore::ExternalSystemSync.where(id: linked))
      assert_equal(kept.size, DataCycleCore::ExternalSystemSync.where(id: kept).count)
    end

    test 'process_content is a no-op when neither content nor sync exist' do
      options = { import: { external_key_path: 'id', external_key_prefix: 'PRE-' } }

      assert_nothing_raised do
        @subject.process_content(utility_object: @utility_object, raw_data: { 'id' => 'dc-del-nothing' }, locale: :de, options:)
      end
    end

    test 'process_content destroys matching content without another importer and counts it as deleted' do
      content = create_content('POI', { name: 'DC Del One', external_key: 'dc-del-1', external_source_id: @local_system.id })
      options = { import: { external_key_path: 'id' } }
      events = []

      ActiveSupport::Notifications.subscribed(->(_name, _s, _f, _id, payload) { events << payload }, DataCycleCore::Generic::Common::ImportCounters::EVENTS[:deleted]) do
        @subject.process_content(utility_object: @utility_object, raw_data: { 'id' => 'dc-del-1' }, locale: :de, options:)
      end

      assert_nil(DataCycleCore::Thing.find_by(id: content.id))
      assert_equal(1, events.size)
      assert_equal(@local_system, events.first[:external_system])
      assert_equal('delete', events.first[:step_name])
      assert_equal('POI', events.first[:template_name])
    end

    test 'process_content hands matching content over to another importer instead of deleting it' do
      content = create_content('POI', { name: 'DC Del Two', external_key: 'dc-del-2', external_source_id: @local_system.id, dc_mongo_collection: 'places', dc_mongo_key: 'doc-2' })
      DataCycleCore::ExternalSystemSync.create!(external_system_id: @other_system.id, sync_type: 'import', external_key: 'dc-del-2-import', syncable: content)
      options = { import: { external_key_path: 'id' } }

      events = []
      ActiveSupport::Notifications.subscribed(->(_name, _s, _f, _id, payload) { events << payload }, DataCycleCore::Generic::Common::ImportCounters::EVENTS[:deleted]) do
        @subject.process_content(utility_object: @utility_object, raw_data: { 'id' => 'dc-del-2' }, locale: :de, options:)
      end

      assert_equal([@other_system.id, 'dc-del-2-import'], [content.reload.external_source_id, content.external_key])
      assert_nil(content.dc_mongo_key)
      assert_empty(events)
    end

    test 'process_content keeps the primary system and its mongo document when another content holds the import key' do
      content = create_content('POI', { name: 'DC Del Taken', external_key: 'dc-del-taken', external_source_id: @local_system.id, dc_mongo_collection: 'places', dc_mongo_key: 'doc-3' })
      create_content('POI', { name: 'DC Del Taken Holder', external_key: 'dc-del-taken-import', external_source_id: @other_system.id })
      DataCycleCore::ExternalSystemSync.create!(external_system_id: @other_system.id, sync_type: 'import', external_key: 'dc-del-taken-import', syncable: content)
      options = { import: { external_key_path: 'id' } }

      @subject.process_content(utility_object: @utility_object, raw_data: { 'id' => 'dc-del-taken' }, locale: :de, options:)

      assert_equal(@local_system.id, content.reload.external_source_id)
      assert_equal('doc-3', content.dc_mongo_key)
    end

    test 'process_content destroys matching content even with a duplicate sync' do
      content = create_content('POI', { name: 'DC Del Three', external_key: 'dc-del-3', external_source_id: @local_system.id })
      DataCycleCore::ExternalSystemSync.create!(external_system_id: @other_system.id, sync_type: 'duplicate', external_key: 'dc-del-3-dup', syncable: content)
      options = { import: { external_key_path: 'id' } }

      events = []
      ActiveSupport::Notifications.subscribed(->(_name, _s, _f, _id, payload) { events << payload }, DataCycleCore::Generic::Common::ImportCounters::EVENTS[:deleted]) do
        @subject.process_content(utility_object: @utility_object, raw_data: { 'id' => 'dc-del-3' }, locale: :de, options:)
      end

      assert_nil(DataCycleCore::Thing.find_by(id: content.id))
      assert_equal(1, events.size)
    end

    test 'process_content hands matching content over to the importer, not to an older duplicate' do
      content = create_content('POI', { name: 'DC Del Four', external_key: 'dc-del-4', external_source_id: @local_system.id })
      # same system, older and synced later: only its sync type keeps the duplicate out
      DataCycleCore::ExternalSystemSync.create!(external_system_id: @other_system.id, sync_type: 'duplicate', external_key: 'dc-del-4-dup', syncable: content, created_at: 2.days.ago, last_successful_sync_at: 1.hour.ago)
      DataCycleCore::ExternalSystemSync.create!(external_system_id: @other_system.id, sync_type: 'import', external_key: 'dc-del-4-import', syncable: content, last_successful_sync_at: 1.day.ago)
      options = { import: { external_key_path: 'id' } }

      @subject.process_content(utility_object: @utility_object, raw_data: { 'id' => 'dc-del-4' }, locale: :de, options:)

      assert_equal([@other_system.id, 'dc-del-4-import'], [content.reload.external_source_id, content.external_key])
    end

    test 'process_content destroys matching content in all its locales' do
      content = create_content('POI', { name: 'DC Del Five', external_key: 'dc-del-5', external_source_id: @local_system.id })
      I18n.with_locale(:en) { update_content(content, { name: 'DC Del Five' }) }
      options = { import: { external_key_path: 'id' } }

      assert_equal([:de, :en], content.reload.available_locales)
      @subject.process_content(utility_object: @utility_object, raw_data: { 'id' => 'dc-del-5' }, locale: :de, options:)

      assert_nil(DataCycleCore::Thing.find_by(id: content.id))
    end

    test 'process_content hands matching content over in all its locales' do
      content = create_content('POI', { name: 'DC Del Six', external_key: 'dc-del-6', external_source_id: @local_system.id })
      I18n.with_locale(:en) { update_content(content, { name: 'DC Del Six' }) }
      DataCycleCore::ExternalSystemSync.create!(external_system_id: @other_system.id, sync_type: 'import', external_key: 'dc-del-6-import', syncable: content)
      options = { import: { external_key_path: 'id' } }

      @subject.process_content(utility_object: @utility_object, raw_data: { 'id' => 'dc-del-6' }, locale: :de, options:)

      assert_equal([@other_system.id, 'dc-del-6-import'], [content.reload.external_source_id, content.external_key])
      assert_equal([:de, :en], content.available_locales)
    end

    test 'process_content deletes instead of handing over when delete_all_duplicates is set' do
      content = create_content('POI', { name: 'DC Del Seven', external_key: 'dc-del-7', external_source_id: @local_system.id })
      DataCycleCore::ExternalSystemSync.create!(external_system_id: @other_system.id, sync_type: 'import', external_key: 'dc-del-7-import', syncable: content)
      options = { import: { external_key_path: 'id', delete_all_duplicates: true } }

      @subject.process_content(utility_object: @utility_object, raw_data: { 'id' => 'dc-del-7' }, locale: :de, options:)

      assert_nil(DataCycleCore::Thing.find_by(id: content.id))
    end

    test 'process_content refreshes and re-exports the contents that lost a sync, not the one it deletes' do
      content = create_content('POI', { name: 'DC Del Refresh', external_key: 'dc-del-refresh', external_source_id: @local_system.id })
      changed = create_content('POI', { name: 'DC Del Changed', external_key: 'dc-del-changed', external_source_id: @other_system.id })
      [content, changed].each { |syncable| DataCycleCore::ExternalSystemSync.create!(external_system_id: @local_system.id, sync_type: 'duplicate', external_key: 'dc-del-refresh', syncable:) }
      options = { import: { external_key_path: 'id' } }
      fan_outs = []

      DataCycleCore.stub(:webhooks, [@local_system.name, @other_system.name]) do
        DataCycleCore::Content::RelatedWebhooks.stub(:fan_out, ->(scope, **kwargs) { fan_outs << [scope.pluck(:id), kwargs] }) do
          @subject.process_content(utility_object: @utility_object, raw_data: { 'id' => 'dc-del-refresh' }, locale: :de, options:)
        end
      end

      assert_nil(DataCycleCore::Thing.find_by(id: content.id))
      assert_equal([[[changed.id], { invalidate_related_cache: true, system_names: [@other_system.name] }]], fan_outs)
    end

    test 'process_content passes the opt-out from related cache invalidation on to the handover' do
      content = create_content('POI', { name: 'DC Del Opt-out', external_key: 'dc-del-opt-out', external_source_id: @local_system.id })
      options = { import: { external_key_path: 'id', invalidate_related_cache: false } }
      handovers = []

      content.stub(:hand_over_to_another_importer, ->(**kwargs) { handovers << kwargs }) do
        DataCycleCore::Thing.stub(:find_by, content) do
          @subject.process_content(utility_object: @utility_object, raw_data: { 'id' => 'dc-del-opt-out' }, locale: :de, options:)
        end
      end

      assert_equal([{ invalidate_related_cache: false }], handovers)
    end
  end
end
