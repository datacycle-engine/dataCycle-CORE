# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ExternalSystemSyncTest < ActiveSupport::TestCase
    def setup
      @content_count = DataCycleCore::Thing.count
      @external_system_count = DataCycleCore::ExternalSystem.count

      data = {
        'name' => 'My_test'
      }

      @data_set = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: data)

      external_thing_data = {
        'key_1' => 'value_1'
      }
      @external_system = DataCycleCore::ExternalSystem.find_by(name: 'Local-System')
      @data_set.add_external_system_data(@external_system, external_thing_data)
    end

    test 'add and update data for external system' do
      assert_equal({ 'key_1' => 'value_1' }, @data_set.external_system_data(@external_system))

      assert_equal(DataCycleCore::Thing.count, @content_count + 1)
      assert_equal(DataCycleCore::ExternalSystem.count, @external_system_count)
      assert_equal(1, @data_set.external_system_syncs.count)

      update_data = { 'new_key_1' => 'new_value_1' }
      @data_set.add_external_system_data(@external_system, update_data)

      assert_equal(update_data, @data_set.external_system_data(@external_system))
    end

    test 'remove data for external system' do
      @data_set.remove_external_system_data(@external_system)

      assert_nil(@data_set.external_system_data(@external_system))

      assert_equal(DataCycleCore::Thing.count, @content_count + 1)
      assert_equal(DataCycleCore::ExternalSystem.count, @external_system_count)
      assert_equal(1, @data_set.external_system_syncs.count)
    end

    test 'delete thing' do
      @data_set.destroy_content

      assert_equal(DataCycleCore::Thing.count, @content_count)
      assert_equal(DataCycleCore::ExternalSystem.count, @external_system_count)
      assert_equal(0, @data_set.external_system_syncs.count)
    end

    test 'delete external system' do
      @external_system.destroy

      assert_equal(DataCycleCore::Thing.count, @content_count + 1)
      assert_equal(DataCycleCore::ExternalSystem.count, @external_system_count - 1)
      assert_equal(0, @data_set.external_system_syncs.count)
    end

    test 'exception_data_from extracts a readable message from the first present known key' do
      assert_equal 'boom', DataCycleCore::ExternalSystemSync.exception_data_from({ 'errors' => 'boom' })['text']
      assert_equal 'boom', DataCycleCore::ExternalSystemSync.exception_data_from({ 'job_message' => 'boom' })['text']
      # symbol-keyed payloads work too
      assert_equal 'boom', DataCycleCore::ExternalSystemSync.exception_data_from({ error: 'boom' })['text']
      # 'errors' takes precedence over 'message'
      assert_equal 'first', DataCycleCore::ExternalSystemSync.exception_data_from({ 'errors' => 'first', 'message' => 'second' })['text']
    end

    test 'exception_data_from handles blanks and strings, and ignores hashes without a known error key' do
      assert_nil DataCycleCore::ExternalSystemSync.exception_data_from(nil)
      assert_nil DataCycleCore::ExternalSystemSync.exception_data_from({})
      assert_equal 'plain error', DataCycleCore::ExternalSystemSync.exception_data_from('plain error')['text']
      # a hash carrying only unrelated keys must not be dumped as an error message
      assert_nil DataCycleCore::ExternalSystemSync.exception_data_from({ 'external_key' => 'x' })
    end

    test 'add_external_system_data records exception_data on failure and clears it on success' do
      @data_set.add_external_system_data(@external_system, { 'errors' => 'geometry invalid' }, 'failure')
      sync = @data_set.external_system_syncs.export.find_by(external_system_id: @external_system.id)

      assert_equal 'failure', sync.status
      assert_equal 'geometry invalid', sync.exception_data['text']

      @data_set.add_external_system_data(@external_system, nil, 'success')

      assert_nil sync.reload.exception_data
    end

    test 'add_external_system_data takes up the export sync another job created after its lookups missed it' do
      content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'Test Artikel 2' })
      other_jobs_sync = content.external_system_syncs.create!(external_system: @external_system, sync_type: 'export', external_key: content.id)

      content.external_system_syncs.stub(:find_by, nil) do
        assert_equal other_jobs_sync.id, content.add_external_system_data(@external_system, {}, 'success', 'export', content.id, false).id
      end

      assert_equal 'success', other_jobs_sync.reload.status
    end

    # Outdooractive imports contents and receives them back as an export: the export call passes
    # the receiver's id without use_key.
    test 'a push to the system a content is imported from leaves its primary origin alone' do
      system = DataCycleCore::ExternalSystem.find_by(identifier: 'remote-system')
      content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { 'name' => 'Pushed to its source' })
      content.update!(external_source_id: system.id, external_key: 'EXP-1')

      webhook_sync = content.external_system_sync_by_system(external_system: system)
      content.add_external_system_data(system, { 'id' => 'REMOTE-ID-2' }, 'success', 'export', 'REMOTE-ID-2', false)
      content.reload

      assert_not_predicate webhook_sync, :is_primary?
      assert_equal [system.id, 'EXP-1'], [content.external_source_id, content.external_key]
      assert_equal content.id, DataCycleCore::Thing.by_external_key(system.id, 'EXP-1').first&.id
      assert_equal ['REMOTE-ID-2'], content.external_system_syncs.export.where(external_system_id: system.id).pluck(:external_key)
    end

    test 'display_exception_data falls back to raw sync data for failures recorded before exception_data existed' do
      sync = @data_set.external_system_syncs.export.find_by(external_system_id: @external_system.id)

      # simulate a pre-existing failure: error status, message only in the raw data, no exception key
      sync.update!(status: 'error', data: { 'errors' => 'legacy geometry error' })

      assert_nil sync.exception_data
      assert_equal 'legacy geometry error', sync.display_exception_data['text']
    end

    test 'display_exception_data returns nil for failures without error text and for non-failures' do
      sync = @data_set.external_system_syncs.export.find_by(external_system_id: @external_system.id)

      sync.update!(status: 'error', data: { 'external_key' => 'x' })

      assert_nil sync.display_exception_data

      sync.update!(status: 'success', data: { 'errors' => 'stale error' })

      assert_nil sync.display_exception_data
    end

    test 'redundant_duplicates returns duplicate syncs repeating an import sync of the same content, system and key' do
      other_system = DataCycleCore::ExternalSystem.where.not(id: @external_system.id).first
      other_content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { 'name' => 'My_other_test' })

      @data_set.external_system_syncs.create!(external_system: @external_system, external_key: 'a', sync_type: 'import')
      redundant = @data_set.external_system_syncs.create!(external_system: @external_system, external_key: 'a', sync_type: 'duplicate')
      @data_set.external_system_syncs.create!(external_system: @external_system, external_key: 'b', sync_type: 'duplicate')
      @data_set.external_system_syncs.create!(external_system: other_system, external_key: 'a', sync_type: 'duplicate')
      other_content.external_system_syncs.create!(external_system: @external_system, external_key: 'a', sync_type: 'duplicate')

      assert_equal [redundant.id], DataCycleCore::ExternalSystemSync.redundant_duplicates.where(syncable_id: [@data_set.id, other_content.id]).pluck(:id)
    end

    test 'redundant_duplicates also returns duplicate syncs repeating the primary source of their content' do
      other_system = DataCycleCore::ExternalSystem.where.not(id: @external_system.id).first
      other_content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { 'name' => 'My_other_test' })
      @data_set.update!(external_source_id: @external_system.id, external_key: 'primary')

      redundant = @data_set.external_system_syncs.create!(external_system: @external_system, external_key: 'primary', sync_type: 'duplicate')
      @data_set.external_system_syncs.create!(external_system: @external_system, external_key: 'other', sync_type: 'duplicate')
      @data_set.external_system_syncs.create!(external_system: other_system, external_key: 'primary', sync_type: 'duplicate')
      other_content.external_system_syncs.create!(external_system: @external_system, external_key: 'primary', sync_type: 'duplicate')

      assert_equal [redundant.id], DataCycleCore::ExternalSystemSync.redundant_duplicates.where(syncable_id: [@data_set.id, other_content.id]).pluck(:id)
    end

    test 'dc:sync:cleanup_duplicates removes the redundant duplicate syncs only with execute=true, limited to a watch list if given' do
      other_content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { 'name' => 'My_other_test' })
      parent = DataCycleCore::TestPreparations.create_content(template_name: 'Vererbte Sprachen', data_hash: { 'name' => 'cleanup_duplicates_parent', 'plain_reference' => [@data_set.id] })
      watch_list = DataCycleCore::TestPreparations.create_watch_list(name: 'cleanup_duplicates')
      DataCycleCore::WatchListDataHash.create!(watch_list_id: watch_list.id, thing_id: @data_set.id)

      [@data_set, other_content].each { |content| content.external_system_syncs.create!(external_system: @external_system, external_key: 'a', sync_type: 'import') }
      redundant = @data_set.external_system_syncs.create!(external_system: @external_system, external_key: 'a', sync_type: 'duplicate')
      kept = @data_set.external_system_syncs.create!(external_system: @external_system, external_key: 'b', sync_type: 'duplicate')
      outside = other_content.external_system_syncs.create!(external_system: @external_system, external_key: 'a', sync_type: 'duplicate')
      duplicates = DataCycleCore::ExternalSystemSync.where(id: [redundant.id, kept.id, outside.id])
      stale = 1.day.ago
      [@data_set, parent].each { |content| content.update_columns(cache_valid_since: stale) }

      assert_output(/^1 duplicate syncs on 1 contents .*\n  #{Regexp.escape(@external_system.name)}: 1\n/) { DataCycleCore::RakeTaskService.invoke('dc:sync:cleanup_duplicates', [watch_list.id]) }
      assert_equal 3, duplicates.count

      assert_output(/^Removed 1 duplicate syncs\.$/) { DataCycleCore::RakeTaskService.invoke('dc:sync:cleanup_duplicates', [watch_list.id, 'true']) }
      assert_equal [kept.id, outside.id].sort, duplicates.pluck(:id).sort
      assert_operator @data_set.reload.cache_valid_since, :>, stale
      assert_operator parent.reload.cache_valid_since, :>, stale

      capture_io { DataCycleCore::RakeTaskService.invoke('dc:sync:cleanup_duplicates', [nil, 'true']) }

      assert_equal [kept.id], duplicates.pluck(:id)
    end

    test 'dc:sync:cleanup_duplicates stops after the count when there is nothing to remove' do
      watch_list = DataCycleCore::TestPreparations.create_watch_list(name: 'cleanup_duplicates_none')

      [nil, 'true'].each do |execute|
        assert_output("0 duplicate syncs on 0 contents repeat the primary source or an import sync\n") { DataCycleCore::RakeTaskService.invoke('dc:sync:cleanup_duplicates', [watch_list.id, execute]) }
      end
    end

    test 'dc:sync:cleanup_duplicates aborts on an unknown collection' do
      _, err = capture_io do
        error = assert_raises(SystemExit) { DataCycleCore::RakeTaskService.invoke('dc:sync:cleanup_duplicates', ['unknown-collection']) }
        assert_not error.success?
      end

      assert_equal "collection not found!\n", err
    end

    test 'dc:sync:switch_primary_source clears the mongo document of the previous primary source' do
      remote_system = DataCycleCore::ExternalSystem.find_by(identifier: 'remote-system')
      content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { 'name' => 'switch_primary_source', 'dc_mongo_collection' => 'places', 'dc_mongo_key' => 'doc-1' })
      content.update!(external_source_id: remote_system.id, external_key: 'old-primary')
      content.external_system_syncs.create!(external_system: @external_system, external_key: 'new-primary', sync_type: 'import')

      capture_subprocess_io { DataCycleCore::RakeTaskService.invoke('dc:sync:switch_primary_source', [remote_system.id, @external_system.id]) }

      assert_equal 'new-primary', content.reload.external_key
      assert_nil content.dc_mongo_key
    end

    test 'external source to external systems sync' do
      external_source_id = DataCycleCore::ExternalSystem.first.id
      external_key = '1234'

      data_set2 = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'Test Artikel 1' })
      data_set2.external_key = external_key
      data_set2.external_source_id = external_source_id
      data_set2.save

      data_set2.external_source_to_external_system_syncs

      assert_equal(DataCycleCore::ExternalSystem.count, @external_system_count)
      assert_equal(1, data_set2.external_system_syncs.count)
      assert_nil(data_set2.external_key)
      assert_nil(data_set2.external_source_id)
      assert_equal(data_set2.external_system_syncs.first.external_system_id, external_source_id)
      assert_equal(data_set2.external_system_syncs.first.external_key, external_key)
    end
  end
end
