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
      @content.update_columns(external_source_id: @primary_external_system.id, external_key: @primary_key)

      @secondary_system_sync = DataCycleCore::ExternalSystemSync.create(syncable: @content, external_system_id: @secondary_system_id, external_key: @secondary_key, status: 'success', sync_type: 'duplicate', data: { external_key: @secondary_key })
    end

    test 'switch_primary_external_system works' do
      @content.switch_primary_external_system(@secondary_system_sync)

      assert_equal(@secondary_system_id, @content.external_source_id)
      assert_equal(@secondary_key, @content.external_key)

      assert(@content.external_system_syncs.exists?(external_system_id: @primary_external_system.id, sync_type: 'duplicate', external_key: @primary_key))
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

      assert_equal [@secondary_system_id, @secondary_system_id], content.embedded_contents.pluck(:external_source_id)
      assert_operator block.reload.cache_valid_since, :>, cache_valid_since
    end

    test 'switch_primary_external_system leaves an embedded content behind whose key the new system already uses' do
      content = DataCycleCore::TestPreparations.create_content(template_name: 'Strukturierter Artikel', data_hash: {
        name: 'Test Strukturierter Artikel 2',
        content_block: [{ name: 'Test Inhaltsblock 2', potential_action: [{ name: 'Test Action 2' }] }]
      })
      block = content.content_block.first
      block.update_columns(external_key: 'TAKEN')
      holder = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'Test Artikel 3' })
      holder.update_columns(external_source_id: @secondary_system_id, external_key: 'TAKEN')
      sync = DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system_id: @secondary_system_id, external_key: 'PROMOTED', status: 'success', sync_type: 'duplicate')

      content.switch_primary_external_system(sync)

      assert_equal @secondary_system_id, content.reload.external_source_id
      assert_nil block.reload.external_source_id
      assert_equal @secondary_system_id, block.potential_action.first.external_source_id
    end

    test 'demote_primary_external_system takes the embedded contents along and keeps their keys for the promote back' do
      content = DataCycleCore::TestPreparations.create_content(template_name: 'Strukturierter Artikel', data_hash: {
        name: 'Test Strukturierter Artikel 3',
        content_block: [{ name: 'Test Inhaltsblock 3', potential_action: [{ name: 'Test Action 3' }] }]
      })
      content.update_columns(external_source_id: @secondary_system_id, external_key: 'DEMOTED')
      content.embedded_contents.update_all(external_source_id: @secondary_system_id)
      block = content.content_block.first
      block.update_columns(external_key: 'BLOCK')

      content.demote_primary_external_system

      assert_equal [nil, nil], content.embedded_contents.pluck(:external_source_id)
      assert_equal 'BLOCK', block.reload.external_key

      content.switch_primary_external_system(content.external_system_syncs.find_by!(external_system_id: @secondary_system_id, external_key: 'DEMOTED'))

      assert_equal [@secondary_system_id, @secondary_system_id], content.embedded_contents.pluck(:external_source_id)
    end

    test 'switch_primary_external_system ActiveRecord::RecordNotUnique' do
      content2 = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'Test Artikel 2' })
      content2.update_columns(external_source_id: @secondary_system_id, external_key: @secondary_key)

      assert_raises(ActiveRecord::RecordNotUnique) do
        @content.switch_primary_external_system(@secondary_system_sync)
      end

      @content.reload

      assert_equal(@primary_external_system.id, @content.external_source_id)
      assert_equal(@primary_key, @content.external_key)

      assert(@content.external_system_syncs.exists?(external_system_id: @secondary_system_id, sync_type: 'duplicate', external_key: @secondary_key))
    end

    test 'demote_primary_external_system stores the external file first and keeps the key as duplicate' do
      user = DataCycleCore::User.find_by(email: 'admin@datacycle.at')

      with_local_import_file do |path|
        image = create_content('Bild', { name: 'Demote Bild', content_url: path })
        image.update_columns(external_source_id: @primary_external_system.id, external_key: 'IMG-1')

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
      image.update_columns(external_source_id: @primary_external_system.id, external_key: 'IMG-2')

      assert_raises(DataCycleCore::Error::Asset::RemoteFileDownloadError) { image.demote_primary_external_system }
      image.reload

      assert_equal @primary_external_system.id, image.external_source_id
      assert_empty image.external_system_syncs
      assert_nil image.asset
    end

    test 'demote_primary_external_system without a primary external system changes nothing' do
      image = create_content('Bild', { name: 'Nicht importiert' })

      image.demote_primary_external_system

      assert_empty image.external_system_syncs
      assert_nil image.reload.asset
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
