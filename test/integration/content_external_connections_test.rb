# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ContentExternalConnectionsTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    before(:all) do
      @content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'TestArtikel' })
      @external_system = DataCycleCore::ExternalSystem.first
      @current_user = DataCycleCore::User.create(DataCycleCore::TestPreparations.load_dummy_data_hash('users', 'user').with_indifferent_access.merge({
        email: "tester_#{Time.now.getutc.to_i}@datacycle.at",
        confirmed_at: 1.day.ago,
        role_id: DataCycleCore::Role.find_by(rank: 99)&.id
      }))
    end

    setup do
      sign_in(@current_user)
    end

    test 'create new external_connection for thing' do
      post create_external_connection_thing_path(@content), params: {
        external_system_sync: {
          external_system_id: @external_system.id,
          external_key: 'test-1'
        }
      }, headers: {
        referer: polymorphic_url(@content)
      }
      follow_redirect!

      assert_response :success
      assert_equal I18n.t('external_connections.new_form.created', locale: @current_user.ui_locale), flash[:success]
    end

    test 'create new external_connection where it already exists' do
      @content.external_system_syncs.create({
        external_system_id: @external_system.id,
        external_key: 'test-1',
        sync_type: 'duplicate'
      })

      post create_external_connection_thing_path(@content), params: {
        external_system_sync: {
          external_system_id: @external_system.id,
          external_key: 'test-1'
        }
      }, headers: {
        referer: polymorphic_url(@content)
      }
      follow_redirect!

      assert_response :success
      assert_equal I18n.t('external_connections.new_form.duplicate_error', locale: @current_user.ui_locale), flash[:error]
    end

    test 'create new external_connection with missing external_source_id throws error' do
      post create_external_connection_thing_path(@content), params: {
        external_system_sync: {
          external_key: 'test-1'
        }
      }, headers: {
        referer: polymorphic_url(@content)
      }
      follow_redirect!

      assert_response :success
      assert_predicate flash[:error], :present?
    end

    test 'remove external_system_sync' do
      sync = @content.external_system_syncs.create({
        external_system_id: @external_system.id,
        external_key: 'test-1',
        sync_type: 'duplicate'
      })

      delete remove_external_connection_thing_path(@content), params: {
        external_system_sync_id: sync.id
      }, headers: {
        referer: polymorphic_url(@content)
      }
      follow_redirect!

      assert_response :success
      assert_equal I18n.t('external_connections.remove_external_system_sync.success', locale: @current_user.ui_locale), flash[:notice]
    end

    test 'the connections show the primary system once and offer no switch onto it' do
      content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'TestArtikel Primary Once' })
      content.update!(external_source_id: @external_system.id, external_key: 'primary-once')
      primary = content.primary_external_system_sync
      duplicate = content.external_system_syncs.create!(external_system_id: @external_system.id, external_key: 'duplicate-once', sync_type: 'duplicate')

      get thing_path(content)

      assert_response :success
      assert_select '.sync-external-key [data-value="primary-once"]', 1
      assert_select "a.switch-primary-external-system-link[href*='#{duplicate.id}']", 1
      assert_select "a[href*='#{primary.id}']", 0
    end

    test 'demote primary external system stores the external file and converts the system' do
      with_local_import_file do |path|
        image = DataCycleCore::TestPreparations.create_content(template_name: 'Bild', data_hash: { name: 'TestBild', content_url: path })
        image.update!(external_source_id: @external_system.id, external_key: 'img-1')

        post demote_primary_external_system_thing_path(image), headers: { referer: polymorphic_url(image) }
        follow_redirect!

        assert_response :success
        assert_equal I18n.t('external_connections.demote_to_sync.success', locale: @current_user.ui_locale), flash[:success]
        image.reload

        assert_nil image.external_source_id
        assert_equal @current_user.id, image.asset.creator_id
      end
    end

    test 'demote primary external system reports a file that cannot be fetched and converts nothing' do
      image = DataCycleCore::TestPreparations.create_content(template_name: 'Bild', data_hash: { name: 'TestBild kaputt', content_url: Rails.root.join('private', 'missing.jpeg').to_s })
      image.update!(external_source_id: @external_system.id, external_key: 'img-2')

      post demote_primary_external_system_thing_path(image), headers: { referer: polymorphic_url(image) }
      follow_redirect!

      assert_response :success
      assert_predicate flash[:error], :present?
      assert_equal @external_system.id, image.reload.external_source_id
    end

    test 'remove external_source with nil value' do
      @content.update(external_source_id: @external_system.id, external_key: 'test-1')

      delete remove_external_connection_thing_path(@content), params: {
        external_system_sync_id: nil
      }, headers: {
        referer: polymorphic_url(@content)
      }
      follow_redirect!

      assert_response :success
      assert_equal I18n.t('external_connections.remove_external_system_sync.success', locale: @current_user.ui_locale), flash[:notice]
    end

    test 'remove external_source clears the mongo document' do
      content = create_content('Artikel', { name: 'TestArtikel Mongo', dc_mongo_collection: 'places', dc_mongo_key: 'doc-1' })
      content.update!(external_source_id: @external_system.id, external_key: 'test-mongo')

      delete remove_external_connection_thing_path(content), headers: {
        referer: polymorphic_url(content)
      }

      assert_nil content.reload.external_source_id
      assert_nil content.dc_mongo_key
    end

    test 'remove external_source with missing param' do
      @content.update(external_source_id: @external_system.id, external_key: 'test-1')

      delete remove_external_connection_thing_path(@content), headers: {
        referer: polymorphic_url(@content)
      }
      follow_redirect!

      assert_response :success
      assert_equal I18n.t('external_connections.remove_external_system_sync.success', locale: @current_user.ui_locale), flash[:notice]
    end
  end
end
