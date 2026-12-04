# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ImportDataHelperTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include Generic::Common::ImportFunctionsDataHelper

    before(:all) do
      @high_priority_system = DataCycleCore::ExternalSystem.find_by(identifier: 'local-system')
      @medium_priority_system = DataCycleCore::ExternalSystem.find_by(identifier: 'remote-system')
      @low_priority_system = DataCycleCore::ExternalSystem.find_by(identifier: 'remote-system-2')

      @content1 = create_content('POI', { name: 'High Priority System', external_key: 'high1', external_source_id: @high_priority_system.id })
      @content1.add_external_system_data(@medium_priority_system, { external_key: 'high-medium' }, 'success', 'duplicate', 'high-medium', false)
      @content1.add_external_system_data(@low_priority_system, { external_key: 'high-low' }, 'success', 'duplicate', 'high-low', false)

      @content2 = create_content('POI', { name: 'Medium Priority System', external_key: 'medium1', external_source_id: @medium_priority_system.id })
      @content2.add_external_system_data(@high_priority_system, { external_key: 'medium-high' }, 'success', 'duplicate', 'medium-high', false)
      @content2.add_external_system_data(@medium_priority_system, { external_key: 'medium-low' }, 'success', 'duplicate', 'medium-low', false)

      @content3 = create_content('POI', { name: 'Low Priority System', external_key: 'low1', external_source_id: @low_priority_system.id })
      @content3.add_external_system_data(@high_priority_system, { external_key: 'low-high' }, 'success', 'duplicate', 'low-high', false)
      @content3.add_external_system_data(@low_priority_system, { external_key: 'low-medium' }, 'success', 'duplicate', 'low-medium', false)

      @priority_list = [@high_priority_system.name, @medium_priority_system.name, @low_priority_system.name]

      @options = {
        primary_system_priority: @priority_list
      }
      @utility_object = DataCycleCore::Generic::ImportObject.new(
        external_source: @high_priority_system,
        import: {
          import_strategy: 'DataCycleCore::Generic::Common::ImportContents',
          source_type: 'contents'
        }
      )
    end

    # Test-cases to determine, wheter to changing the primary system or not
    test 'system should become primary - returns true' do
      assert(update_primary_system?(@content2, @high_priority_system, 'medium-high', @options))
    end

    test 'system should not become primary - returns false' do
      assert_not(update_primary_system?(@content2, @low_priority_system, 'medium-low', @options))
    end

    test 'system already is primary - returns false' do
      assert_not(update_primary_system?(@content2, @medium_priority_system, 'medium1', @options))
    end

    test 'system not in priority list - returns false' do
      unknown_system = DataCycleCore::ExternalSystem.find_by(identifier: 'remote-system-3')

      assert_not(update_primary_system?(@content2, unknown_system, 'medium-unknown', @options))
    end

    test 'content is local - returns false' do
      content = create_content('POI', { name: 'Local Content' })

      assert_not(update_primary_system?(content, @high_priority_system, 'medium-high', @options))
    end

    test 'priority list does not exist - returns false' do
      priority_list = {
        something_else: {}
      }

      assert_not(update_primary_system?(@content2, @high_priority_system, 'medium-high', priority_list))
    end

    # Test-cases to change the primary system
    test 'does not change anything if sync to delete is not found' do
      change_content = create_content('POI', { name: 'Change Content ', external_key: 'medium2', external_source_id: @medium_priority_system.id })
      change_content.add_external_system_data(@high_priority_system, { external_key: 'medium-high-2' }, 'success', 'duplicate', 'medium-high-2', false)
      data = { 'external_key' => 'medium-high-2' }

      delete_hash = change_primary_system!(content: change_content, data:, new_external_source: @low_priority_system)

      # #33550: the primary origin is a sync now, so the pending change shows up on the syncs / the
      # sync-backed accessors, not on ActiveRecord attribute dirty-tracking (the columns are gone).
      assert(change_content.external_system_syncs.any?(&:changed?))
      assert_not_equal({}, delete_hash)
      assert_equal(@low_priority_system.id, change_content.external_source_id)
      assert_equal('medium-high-2', change_content.external_key)
      assert_equal(change_content.external_system_syncs.pluck(:external_system_id).sort, [@high_priority_system.id, @medium_priority_system.id].sort)
    end

    test 'marks the old sync for destruction and updates content source/key' do
      change_content = create_content('POI', { name: 'Change Content 2', external_key: 'medium3', external_source_id: @medium_priority_system.id })
      change_content.add_external_system_data(@high_priority_system, { external_key: 'medium-high-3' }, 'success', 'duplicate', 'medium-high-3', false)
      change_content.add_external_system_data(@low_priority_system, { external_key: 'medium-low-3' }, 'success', 'duplicate', 'medium-low-3', false)

      data = {
        'external_key' => 'medium-high-3'
      }

      delete_hash = change_primary_system!(content: change_content, data:, new_external_source: @high_priority_system)

      # #33550: external_source_id / external_key are backed by the primary sync now (no AR dirty
      # attributes), so assert the pending accessor values rather than changed_attributes.
      assert_equal(@high_priority_system.id, change_content.external_source_id)
      assert_equal('medium-high-3', change_content.external_key)

      change_content.save

      assert_equal(@high_priority_system.id, change_content.external_source_id)
      assert_equal('medium-high-3', change_content.external_key)

      # the promoted origin (high) is the primary sync; the other systems remain as non-primary syncs
      secondary_ids = change_content.external_system_syncs.where(is_primary: false).pluck(:external_system_id)

      assert_equal([@medium_priority_system.id, @low_priority_system.id].sort, secondary_ids.sort)
      assert_not_equal({}, delete_hash)
    end

    # #33550 #1: the switch is staged in-memory only and persists with the content save, so it is atomic
    # with the import (a failed/rolled-back content save leaves the primary origin untouched) - for both
    # the "new origin already exists as a sync" (target) and "brand-new origin" branches alike.
    test 'change_primary_system does not persist the switch until the content is saved' do
      content = create_content('POI', { name: 'Atomic Target', external_key: 'atom-med', external_source_id: @medium_priority_system.id })
      content.add_external_system_data(@high_priority_system, { external_key: 'atom-high' }, 'success', 'duplicate', 'atom-high', false)

      content.change_primary_system(@high_priority_system, 'atom-high')

      # a fresh read from the DB still shows the original primary - nothing was eagerly committed
      fresh = DataCycleCore::Thing.find(content.id)

      assert_equal(@medium_priority_system.id, fresh.external_source_id)
      assert_equal('atom-med', fresh.external_key)
    end

    test 'change_primary_system rolls back with the content-save transaction (target branch)' do
      content = create_content('POI', { name: 'Rollback Target', external_key: 'rbt-med', external_source_id: @medium_priority_system.id })
      content.add_external_system_data(@high_priority_system, { external_key: 'rbt-high' }, 'success', 'duplicate', 'rbt-high', false)

      content.change_primary_system(@high_priority_system, 'rbt-high')
      ActiveRecord::Base.transaction do
        content.save!
        raise ActiveRecord::Rollback
      end

      fresh = DataCycleCore::Thing.find(content.id)
      high_sync = fresh.external_system_syncs.find_by(external_system_id: @high_priority_system.id, external_key: 'rbt-high')

      assert_equal(@medium_priority_system.id, fresh.external_source_id)
      assert_equal('rbt-med', fresh.external_key)
      assert_not(high_sync.is_primary)
    end

    test 'change_primary_system persists the switch on save (target branch)' do
      content = create_content('POI', { name: 'Persist Target', external_key: 'pt-med', external_source_id: @medium_priority_system.id })
      content.add_external_system_data(@high_priority_system, { external_key: 'pt-high' }, 'success', 'duplicate', 'pt-high', false)

      content.change_primary_system(@high_priority_system, 'pt-high')
      content.save!

      fresh = DataCycleCore::Thing.find(content.id)

      assert_equal(@high_priority_system.id, fresh.external_source_id)
      assert_equal('pt-high', fresh.external_key)
      assert(fresh.external_system_syncs.exists?(external_system_id: @medium_priority_system.id, external_key: 'pt-med', is_primary: false))
    end

    # #33550 #2: demoting the old primary to a duplicate would collide with an already-existing same-Thing
    # (system, key, duplicate) sync; the switch drops the redundant one instead of raising RecordNotUnique.
    test 'change_primary_system merges a redundant duplicate sync on demote' do
      content = create_content('POI', { name: 'Merge Demote', external_key: 'merge-a', external_source_id: @medium_priority_system.id })
      DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system_id: @medium_priority_system.id, external_key: 'merge-a', sync_type: 'duplicate', status: 'success', is_primary: false)

      content.change_primary_system(@high_priority_system, 'merge-b')
      assert_nothing_raised { content.save! }

      medium_syncs = DataCycleCore::Thing.find(content.id).external_system_syncs.where(external_system_id: @medium_priority_system.id, external_key: 'merge-a')

      assert_equal(1, medium_syncs.count)
      assert_not(medium_syncs.first.is_primary)
    end

    test 'new_key is blank - should not become primary' do
      assert_not(update_primary_key?(@content1, nil))
      assert_not(update_primary_key?(@content1, ''))
      assert_not(update_primary_key?(@content1, DataCycleCore::Generic::Common::ExternalKeyProxy.new('')))
      assert_not(update_primary_key?(@content1, DataCycleCore::Generic::Common::ExternalKeyProxy.new(nil)))
    end

    test 'new_key does not respond_to priority - should not become primary' do
      assert_not(update_primary_key?(@content1, 'test-1'))
    end

    test 'new_key has no priority - should not become primary' do
      new_key = DataCycleCore::Generic::Common::ExternalKeyProxy.new('test-1')

      assert_not(update_primary_key?(@content1, new_key))

      new_key = DataCycleCore::Generic::Common::ExternalKeyProxy.new('test-1', nil)

      assert_not(update_primary_key?(@content1, new_key))
    end

    test 'current key has lower or same index - should not become primary' do
      @content1.set_data_hash(data_hash: { dc_ext_key_priority: 1 })

      new_key = DataCycleCore::Generic::Common::ExternalKeyProxy.new('test-1', 2)

      assert_not(update_primary_key?(@content1, new_key))

      new_key = DataCycleCore::Generic::Common::ExternalKeyProxy.new('test-1', 1)

      assert_not(update_primary_key?(@content1, new_key))
    end

    test 'current key has no index - should become primary' do
      new_key = DataCycleCore::Generic::Common::ExternalKeyProxy.new('test-1', 1)

      assert(update_primary_key?(@content1, new_key))
    end

    test 'current key has higher index - should become primary' do
      @content1.set_data_hash(data_hash: { dc_ext_key_priority: 2 })
      new_key = DataCycleCore::Generic::Common::ExternalKeyProxy.new('test-1', 1)

      assert(update_primary_key?(@content1, new_key))
    end

    test 'thing with new key exists - should not become primary' do
      @content1.set_data_hash(data_hash: { dc_ext_key_priority: 2 })
      create_content('POI', { name: 'Existing Thing', external_key: 'test-1', external_source_id: @high_priority_system.id })
      new_key = DataCycleCore::Generic::Common::ExternalKeyProxy.new('test-1', 1)

      assert_not(update_primary_key?(@content1, new_key))
    end

    test 'thing gets rolled back if validation fails' do
      template = DataCycleCore::ThingTemplate.find_by(template_name: 'Event')
      data = { 'external_key' => 'rollback1', 'name' => 'Test Event', 'url' => 'invalid-url' }
      content = create_or_update_content(utility_object: @utility_object, template:, data:)

      assert_nil(content)
      assert_nil(DataCycleCore::Thing.with_primary_external_origin(@utility_object.external_source.id, 'rollback1').first)
    end

    test 'keeps id for lookup but excludes it from the data hash passed to set_data_hash' do
      template = DataCycleCore::ThingTemplate.find_by(template_name: 'POI')
      content = create_content('POI', { name: 'Original Name', external_key: 'id-exclude-1', external_source_id: @utility_object.external_source.id })

      lookup_data = nil
      set_data_hash_arg = nil
      capture_lookup = lambda do |data:, **|
        lookup_data = data
        content
      end
      capture_set_data_hash = lambda do |**kwargs|
        set_data_hash_arg = kwargs[:data_hash]
        true
      end

      data = { 'id' => content.id, 'external_key' => content.external_key, 'name' => 'Updated Name' }

      content.stub(:set_data_hash, capture_set_data_hash) do
        stub(:find_or_initialize_content, capture_lookup) do
          create_or_update_content(utility_object: @utility_object, template:, data:)
        end
      end

      # 'id' must stay available for the lookup (find_thing) ...
      assert_equal(content.id, lookup_data['id'])
      # ... but must not be forwarded into set_data_hash, as it is not a writable schema property
      assert_not(set_data_hash_arg.key?('id'), "'id' must be excluded from the data hash passed to set_data_hash")
      assert_equal('Updated Name', set_data_hash_arg['name'])
    end
  end
end
