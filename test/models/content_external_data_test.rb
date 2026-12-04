# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ContentExternalDataTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @primary_key = '4321'
      @primary_external_system = DataCycleCore::ExternalSystem.first

      @secondary_key = '1234'
      @secondary_system_id = ExternalSystem.last.id

      @content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'Test Artikel 1' })
      @content.update(external_source_id: @primary_external_system.id, external_key: @primary_key)

      @secondary_system_sync = DataCycleCore::ExternalSystemSync.create(syncable: @content, external_system_id: @secondary_system_id, external_key: @secondary_key, status: 'success', sync_type: 'duplicate', data: { external_key: @secondary_key })

      @local_system = DataCycleCore::ExternalSystem.find_by(identifier: 'local-system')
      @importing_system = DataCycleCore::ExternalSystem.find_by(identifier: 'remote-system')
      @other_importing_system = DataCycleCore::ExternalSystem.find_by(identifier: 'test-system-1')
      @not_importing_system = DataCycleCore::ExternalSystem.find_by(identifier: 'remote-system-2')
    end

    test 'switch_primary_external_system works' do
      @content.switch_primary_external_system(@secondary_system_sync)

      assert_equal(@secondary_system_id, @content.external_source_id)
      assert_equal(@secondary_key, @content.external_key)

      assert(@content.external_system_syncs.exists?(external_system_id: @primary_external_system.id, sync_type: 'duplicate', external_key: @primary_key))
    end

    test 'switch_primary_external_system onto the primary connection itself changes nothing' do
      content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'Test Artikel Switch Self' })
      content.update!(external_source_id: @primary_external_system.id, external_key: 'SELF')

      content.switch_primary_external_system(DataCycleCore::ExternalSystemSync.find(content.primary_external_system_sync.id))
      content.reload

      assert_equal [@primary_external_system.id, 'SELF'], [content.external_source_id, content.external_key]
      assert_equal 1, content.external_system_syncs.count
    end

    test 'switch_primary_external_system carries the embedded contents along' do
      content = DataCycleCore::TestPreparations.create_content(template_name: 'Strukturierter Artikel', data_hash: {
        name: 'Test Strukturierter Artikel 1',
        content_block: [{ name: 'Test Inhaltsblock 1', potential_action: [{ name: 'Test Action 1' }] }]
      })
      block = content.content_block.first
      cache_valid_since = block.cache_valid_since
      sync = DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system_id: @secondary_system_id, external_key: 'PROMOTED', status: 'success', sync_type: 'duplicate')

      content.switch_primary_external_system(sync)

      assert_equal [@secondary_system_id, @secondary_system_id], content.embedded_contents.map(&:external_source_id)
      assert_operator block.reload.cache_valid_since, :>, cache_valid_since
    end

    test 'switch_primary_external_system leaves an embedded content behind whose key the new system already uses' do
      content = DataCycleCore::TestPreparations.create_content(template_name: 'Strukturierter Artikel', data_hash: {
        name: 'Test Strukturierter Artikel 2',
        content_block: [{ name: 'Test Inhaltsblock 2', potential_action: [{ name: 'Test Action 2' }] }]
      })
      block = content.content_block.first
      block.update_columns(local_key: 'TAKEN')
      holder = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'Test Artikel 3' })
      holder.update!(external_source_id: @secondary_system_id, external_key: 'TAKEN')
      sync = DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system_id: @secondary_system_id, external_key: 'PROMOTED', status: 'success', sync_type: 'duplicate')

      content.switch_primary_external_system(sync)

      assert_equal @secondary_system_id, content.reload.external_source_id
      assert_nil block.reload.external_source_id
      assert_equal 'TAKEN', block.local_key
      assert_equal @secondary_system_id, block.potential_action.first.external_source_id
    end

    test 'demote_primary_external_system takes the embedded contents along and keeps their keys for the promote back' do
      content = DataCycleCore::TestPreparations.create_content(template_name: 'Strukturierter Artikel', data_hash: {
        name: 'Test Strukturierter Artikel 3',
        content_block: [{ name: 'Test Inhaltsblock 3', potential_action: [{ name: 'Test Action 3' }] }]
      })
      content.update!(external_source_id: @secondary_system_id, external_key: 'DEMOTED')
      content.embedded_contents.each { |embedded| embedded.update!(external_source_id: @secondary_system_id) }
      block = content.content_block.first
      block.update!(external_key: 'BLOCK')

      content.demote_primary_external_system

      assert_equal [nil, nil], content.embedded_contents.map(&:external_source_id)
      assert_equal 'BLOCK', block.reload.local_key

      content.switch_primary_external_system(content.external_system_syncs.find_by!(external_system_id: @secondary_system_id, external_key: 'DEMOTED'))

      assert_equal [@secondary_system_id, @secondary_system_id], content.embedded_contents.map(&:external_source_id)
      assert_equal 'BLOCK', block.reload.external_key
      assert_nil block.local_key
    end

    # A content with two blocks: the first one another content holds as well, the second one is its
    # own, but that block's action is held by the other content's block too.
    def create_content_sharing_blocks(name)
      content = DataCycleCore::TestPreparations.create_content(template_name: 'Strukturierter Artikel', data_hash: {
        name:,
        content_block: [
          { name: "#{name} shared block", potential_action: [{ name: "#{name} action of the shared block" }] },
          { name: "#{name} own block", potential_action: [{ name: "#{name} shared action" }] }
        ]
      })
      shared, own = content.content_block.to_a
      other = DataCycleCore::TestPreparations.create_content(template_name: 'Strukturierter Artikel', data_hash: {
        name: "#{name} other",
        content_block: [{ name: "#{name} other block" }]
      })
      DataCycleCore::ContentContent.create!(content_a_id: other.id, relation_a: 'content_block', content_b_id: shared.id)
      DataCycleCore::ContentContent.create!(content_a_id: other.content_block.first.id, relation_a: 'potential_action', content_b_id: own.potential_action.first.id)

      [content, shared, own, other]
    end

    test 'demote_primary_external_system leaves the blocks another content holds with their system, nested blocks included' do
      content, shared, own = create_content_sharing_blocks('Test Strukturierter Artikel 4')
      content.update!(external_source_id: @secondary_system_id, external_key: 'DEMOTED_SHARING')
      content.embedded_contents.each { |embedded| embedded.update!(external_source_id: @secondary_system_id) }

      content.demote_primary_external_system

      assert_equal @secondary_system_id, shared.reload.external_source_id
      assert_equal @secondary_system_id, shared.potential_action.first.external_source_id
      assert_nil own.reload.external_source_id
      assert_equal @secondary_system_id, own.potential_action.first.external_source_id
    end

    test 'switch_primary_external_system leaves the blocks a content outside the new system holds with their system, nested blocks included' do
      content, shared, own = create_content_sharing_blocks('Test Strukturierter Artikel 5')
      sync = DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system_id: @secondary_system_id, external_key: 'PROMOTED_SHARING', status: 'success', sync_type: 'duplicate')

      content.switch_primary_external_system(sync)

      assert_nil shared.reload.external_source_id
      assert_nil shared.potential_action.first.external_source_id
      assert_equal @secondary_system_id, own.reload.external_source_id
      assert_nil own.potential_action.first.external_source_id
    end

    test 'switch_primary_external_system takes a shared block along once its other contents belong to the new system' do
      content, shared, _own, other = create_content_sharing_blocks('Test Strukturierter Artikel 6')
      other.switch_primary_external_system(DataCycleCore::ExternalSystemSync.create!(syncable: other, external_system_id: @secondary_system_id, external_key: 'PROMOTED_FIRST', status: 'success', sync_type: 'duplicate'))

      assert_nil shared.reload.external_source_id

      content.switch_primary_external_system(DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system_id: @secondary_system_id, external_key: 'PROMOTED_LAST', status: 'success', sync_type: 'duplicate'))

      assert_equal [@secondary_system_id] * 4, content.embedded_contents.map(&:external_source_id)
    end

    test 'switch_primary_external_system ActiveRecord::RecordNotUnique' do
      content2 = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'Test Artikel 2' })
      content2.update(external_source_id: @secondary_system_id, external_key: @secondary_key)

      assert_raises(ActiveRecord::RecordNotUnique) do
        @content.switch_primary_external_system(@secondary_system_sync)
      end

      @content.reload

      assert_equal(@primary_external_system.id, @content.external_source_id)
      assert_equal(@primary_key, @content.external_key)

      assert(@content.external_system_syncs.exists?(external_system_id: @secondary_system_id, sync_type: 'duplicate', external_key: @secondary_key))
    end

    test 'switch_primary_external_system clears the mongo document of the previous system' do
      content = create_content('Artikel', { name: 'Mongo Switch Artikel', dc_mongo_collection: 'places', dc_mongo_key: 'doc-1' })
      content.update!(external_source_id: @primary_external_system.id, external_key: 'MONGO-OLD')
      sync = DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system_id: @secondary_system_id, external_key: 'MONGO-NEW', status: 'success', sync_type: 'duplicate')

      content.switch_primary_external_system(sync)

      assert_nil content.reload.dc_mongo_key
    end

    test 'demote_primary_external_system stores the external file first and keeps the key as duplicate' do
      user = DataCycleCore::User.find_by(email: 'admin@datacycle.at')

      with_local_import_file do |path|
        image = create_content('Bild', { name: 'Demote Bild', content_url: path })
        image.update!(external_source_id: @primary_external_system.id, external_key: 'IMG-1')

        image.demote_primary_external_system(user)
        image.reload

        assert_nil image.external_source_id
        assert(image.external_system_syncs.exists?(external_system_id: @primary_external_system.id, sync_type: 'duplicate', external_key: 'IMG-1'))
        assert_equal user.id, image.asset.creator_id
        assert image.content_url.end_with?("/assets/#{image.id}/#{image.asset.filename}")
      end
    end

    test 'demote_primary_external_system leaves the content with its source when the file cannot be fetched' do
      image = create_content('Bild', { name: 'Demote kaputt', content_url: Rails.root.join('private', 'missing.jpeg').to_s })
      image.update!(external_source_id: @primary_external_system.id, external_key: 'IMG-2')

      assert_raises(DataCycleCore::Error::Asset::RemoteFileDownloadError) { image.demote_primary_external_system }
      image.reload

      assert_equal @primary_external_system.id, image.external_source_id
      assert_equal [[@primary_external_system.id, 'IMG-2', true]], image.external_system_syncs.pluck(:external_system_id, :external_key, :is_primary)
      assert_nil image.asset
    end

    test 'demote_primary_external_system merges a duplicate sync that repeats the primary one' do
      content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'Test Artikel Demote Merge' })
      content.update!(external_source_id: @primary_external_system.id, external_key: 'DEMOTE-MERGE')
      DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system_id: @primary_external_system.id, external_key: 'DEMOTE-MERGE', status: 'success', sync_type: 'duplicate')

      content.demote_primary_external_system

      assert_nil content.reload.external_source_id
      assert_equal [['duplicate', false]], content.external_system_syncs.pluck(:sync_type, :is_primary)
    end

    test 'demote_primary_external_system without a primary external system changes nothing' do
      image = create_content('Bild', { name: 'Nicht importiert' })

      image.demote_primary_external_system

      assert_empty image.external_system_syncs
      assert_nil image.reload.asset
    end

    test 'demote_primary_external_system clears the mongo document' do
      content = create_content('Artikel', { name: 'Mongo Demote Artikel', dc_mongo_collection: 'places', dc_mongo_key: 'doc-1' })
      content.update!(external_source_id: @primary_external_system.id, external_key: 'MONGO-DEMOTED')

      content.demote_primary_external_system

      assert_nil content.reload.dc_mongo_key
    end

    test 'clear_mongo_source drops the mongo document and keeps the other metadata' do
      content = create_content('Artikel', { name: 'Mongo Clear Artikel', dc_mongo_collection: 'places', dc_mongo_key: 'doc-1', dc_ext_key_priority: 3 })

      assert_equal 'doc-1', content.dc_mongo_key, 'guard: this read memoizes the key'

      content.clear_mongo_source

      assert_nil content.dc_mongo_key
      content.reload

      assert_nil content.dc_mongo_collection
      assert_nil content.dc_mongo_key
      assert_equal 3, content.dc_ext_key_priority
    end

    test 'clear_mongo_source keeps a value another instance wrote after this one was loaded' do
      content = create_content('Artikel', { name: 'Mongo Clear Stale Artikel', dc_mongo_collection: 'places', dc_mongo_key: 'doc-1', dc_ext_key_priority: 3 })
      other = DataCycleCore::Thing.find(content.id)
      other.update_columns(metadata: other.metadata.merge('dc_ext_key_priority' => 7))

      content.clear_mongo_source

      assert_not content.metadata_changed?
      content.reload

      assert_nil content.dc_mongo_key
      assert_equal 7, content.dc_ext_key_priority
    end

    test 'clear_mongo_source leaves a content without mongo keys alone' do
      content = create_content('Artikel', { name: 'Mongo Clear Plain Artikel', dc_ext_key_priority: 3 })

      assert_no_queries { content.clear_mongo_source }

      content.update_columns(metadata: nil)

      assert_no_queries { content.clear_mongo_source }
      assert_nil content.reload.metadata
    end

    test 'hand_over_to_another_importer makes the import sync synced last the primary' do
      content = create_content('Artikel', { name: 'Übergabe an Import' })
      content.update!(external_source_id: @local_system.id, external_key: 'HAND-OVER-1')
      earlier = DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system: @importing_system, external_key: 'HAND-OVER-EARLIER', sync_type: 'import', last_successful_sync_at: 2.days.ago)
      DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system: @other_importing_system, external_key: 'HAND-OVER-LATER', sync_type: 'import', last_successful_sync_at: 1.day.ago)

      assert content.hand_over_to_another_importer
      content.reload

      assert_equal [@other_importing_system.id, 'HAND-OVER-LATER'], [content.external_source_id, content.external_key]
      assert_equal [earlier.id], content.external_system_syncs.where(is_primary: false).pluck(:id)
    end

    test 'hand_over_to_another_importer prefers an import sync that synced to one that never did' do
      content = create_content('Artikel', { name: 'Nie synchronisierter Import' })
      content.update!(external_source_id: @local_system.id, external_key: 'HAND-OVER-5')
      DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system: @other_importing_system, external_key: 'HAND-OVER-SYNCED', sync_type: 'import', last_successful_sync_at: 1.day.ago)
      # the newer row, so only its missing sync date keeps it out
      DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system: @importing_system, external_key: 'HAND-OVER-NEVER-SYNCED', sync_type: 'import')

      assert content.hand_over_to_another_importer
      assert_equal [@other_importing_system.id, 'HAND-OVER-SYNCED'], [content.reload.external_source_id, content.external_key]
    end

    test 'hand_over_to_another_importer refreshes the payload and re-exports it to every receiver but the deleting system' do
      content = create_content('Artikel', { name: 'Übergabe mit Webhooks' })
      content.update!(external_source_id: @local_system.id, external_key: 'HAND-OVER-6')
      content.update_columns(cache_valid_since: 1.day.ago)
      DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system: @importing_system, external_key: 'HAND-OVER-6-IMPORT', sync_type: 'import', last_successful_sync_at: 1.day.ago)
      webhooks = []

      content.stub(:execute_update_webhooks, ->(**kwargs) { webhooks << [content.webhook_source, kwargs] }) do
        assert content.hand_over_to_another_importer(invalidate_related_cache: false)
      end

      assert_equal [[@local_system.name, { invalidate_related_cache: false }]], webhooks
      assert_operator content.reload.cache_valid_since, :>, 1.minute.ago
    end

    test 'hand_over_to_another_importer passes over every sync but an active import' do
      content = create_content('Artikel', { name: 'Keine Übergabe' })
      content.update!(external_source_id: @local_system.id, external_key: 'HAND-OVER-2')
      DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system: @importing_system, external_key: 'HAND-OVER-DUPLICATE', sync_type: 'duplicate')
      DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system: @importing_system, external_key: 'HAND-OVER-EXPORT', sync_type: 'export')
      DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system: @not_importing_system, external_key: 'HAND-OVER-NO-IMPORT', sync_type: 'import')
      DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system: @other_importing_system, external_key: 'HAND-OVER-DEACTIVATED', sync_type: 'import')
      @other_importing_system.update_columns(deactivated: true)

      assert_not content.hand_over_to_another_importer
      assert_equal [@local_system.id, 'HAND-OVER-2'], [content.reload.external_source_id, content.external_key]
      assert_equal 4, content.external_system_syncs.where(is_primary: false).count
    ensure
      @other_importing_system.update_columns(deactivated: false)
    end

    test 'hand_over_to_another_importer keeps the primary and the syncs when another content holds the key of the import sync' do
      holder = create_content('Artikel', { name: 'Hält den Schlüssel' })
      holder.update!(external_source_id: @importing_system.id, external_key: 'HAND-OVER-TAKEN')
      content = create_content('Artikel', { name: 'Übergabe blockiert' })
      content.update!(external_source_id: @local_system.id, external_key: 'HAND-OVER-3')
      import_sync = DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system: @importing_system, external_key: 'HAND-OVER-TAKEN', sync_type: 'import')

      assert content.hand_over_to_another_importer
      assert_equal [@local_system.id, 'HAND-OVER-3'], [content.reload.external_source_id, content.external_key]
      assert_equal [import_sync.id], content.external_system_syncs.where(is_primary: false).pluck(:id)
    end

    test 'hand_over_to_another_importer passes over an import sync whose key another content holds' do
      holder = create_content('Artikel', { name: 'Hält den neueren Schlüssel' })
      holder.update!(external_source_id: @other_importing_system.id, external_key: 'HAND-OVER-7-TAKEN')
      content = create_content('Artikel', { name: 'Übergabe an den freien Schlüssel' })
      content.update!(external_source_id: @local_system.id, external_key: 'HAND-OVER-7')
      taken = DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system: @other_importing_system, external_key: 'HAND-OVER-7-TAKEN', sync_type: 'import', last_successful_sync_at: 1.day.ago)
      DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system: @importing_system, external_key: 'HAND-OVER-7-FREE', sync_type: 'import', last_successful_sync_at: 2.days.ago)

      assert content.hand_over_to_another_importer
      assert_equal [@importing_system.id, 'HAND-OVER-7-FREE'], [content.reload.external_source_id, content.external_key]
      assert_equal [taken.id], content.external_system_syncs.where(is_primary: false).pluck(:id)
      assert_equal [@other_importing_system.id, 'HAND-OVER-7-TAKEN'], [holder.reload.external_source_id, holder.external_key]
    end

    test 'hand_over_to_another_importer passes over the primary origin, an import sync itself' do
      content = create_content('Artikel', { name: 'Eigene Verknüpfung' })
      content.update!(external_source_id: @importing_system.id, external_key: 'HAND-OVER-4')
      content.primary_external_system_sync.update!(last_successful_sync_at: 1.day.ago)

      assert_not content.hand_over_to_another_importer

      DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system: @importing_system, external_key: 'HAND-OVER-4-OTHER', sync_type: 'import', last_successful_sync_at: 2.days.ago)

      assert content.hand_over_to_another_importer
      assert_equal [@importing_system.id, 'HAND-OVER-4-OTHER'], [content.reload.external_source_id, content.external_key]
    end

    test 'download_external_asset stores the file behind content_url as an asset of its own' do
      user = DataCycleCore::User.find_by(email: 'admin@datacycle.at')

      with_local_import_file do |path|
        image = create_content('Bild', { name: 'Externes Bild', content_url: path })

        assert_equal path, image.content_url

        asset = image.download_external_asset(user.id)
        image.reload

        assert_predicate asset.file, :attached?
        assert_equal user.id, asset.creator_id
        assert_equal asset, image.asset
        assert image.content_url.end_with?("/assets/#{image.id}/#{asset.filename}")
      end
    end

    test 'download_external_asset leaves a content with an asset or without content_url alone' do
      uploaded = create_content('Bild', { name: 'Hochgeladen', asset: upload_image('test_rgb.jpeg').id })
      without_url = create_content('Bild', { name: 'Ohne URL' })

      assert_nil uploaded.download_external_asset
      assert_nil without_url.download_external_asset
      assert_nil without_url.reload.asset
    end

    test 'download_external_asset removes the asset again when the content rejects it' do
      with_local_import_file do |path|
        image = create_content('Bild', { name: 'Abgelehnt', content_url: path })

        image.stub(:set_data_hash, false) do
          assert_raises(ActiveRecord::RecordInvalid) { image.download_external_asset }
        end

        assert_nil image.reload.asset
        assert_not DataCycleCore::Image.exists?(name: 'Abgelehnt')
      end
    end
  end
end
