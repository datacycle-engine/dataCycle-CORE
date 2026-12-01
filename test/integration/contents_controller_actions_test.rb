# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ContentsControllerActionsTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    before(:all) do
      @content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'ContentsControllerArtikel' })
      @source = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'ContentsControllerSource' })
      @lock_content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'ContentsControllerLockArtikel' })
      @external_system = DataCycleCore::ExternalSystem.first
      @external_content = DataCycleCore::TestPreparations.create_content(
        template_name: 'Artikel',
        data_hash: {
          name: 'ContentsControllerExternalArtikel',
          external_key: 'contents-controller-test-key',
          external_source_id: @external_system.id
        }
      )
    end

    setup do
      @current_user = User.find_by(email: 'admin@datacycle.at')
      sign_in(@current_user)
    end

    test 'bulk_create creates contents and a stored filter' do
      assert_difference -> { DataCycleCore::StoredFilter.where(user_id: @current_user.id).count } do
        post bulk_create_things_path, params: {
          template: 'Artikel',
          overlay_id: 'bulk-create-overlay',
          thing: {
            '0' => { datahash: { name: 'BulkCreateArtikel 1' }, locale: 'de', uploader_field_id: 'field-1' },
            '1' => { datahash: { name: 'BulkCreateArtikel 2' }, locale: 'de', uploader_field_id: 'field-2' }
          }
        }
      end

      assert_response :ok
      assert_predicate DataCycleCore::Thing.where_translated_value(name: 'BulkCreateArtikel 1'), :exists?
      assert_predicate DataCycleCore::Thing.where_translated_value(name: 'BulkCreateArtikel 2'), :exists?
    end

    # The asset uploader saves the complete files and keeps the others in the dialog (#52687); the
    # overview after the last save lists every content saved from that dialog, not only the last batch.
    test 'bulk_create includes the contents saved earlier from the same dialog in its stored filter' do
      post bulk_create_things_path, params: {
        template: 'Artikel',
        overlay_id: 'bulk-create-overlay',
        saved_content_ids: [@content.id, 'not-a-uuid', ''],
        thing: { '0' => { datahash: { name: 'BulkCreateArtikel After Partial Save' }, locale: 'de', uploader_field_id: 'field-1' } }
      }

      assert_response :ok

      created = DataCycleCore::Thing.where_translated_value(name: 'BulkCreateArtikel After Partial Save').first
      stored_filter = DataCycleCore::StoredFilter.where(user_id: @current_user.id).order(:created_at).last

      content_ids_filter = stored_filter.parameters.find { |parameter| parameter['t'] == 'content_ids' }

      assert_equal [@content.id, created.id].sort, content_ids_filter['v'].sort
    end

    test 'bulk_create without thing params returns no content' do
      assert_no_difference -> { DataCycleCore::Thing.count } do
        post bulk_create_things_path, params: { template: 'Artikel' }
      end

      assert_response :no_content
    end

    test 'edit_by_external_key redirects to edit path of matching content' do
      get "/things/external/#{@external_system.id}/#{@external_content.external_key}/edit"

      assert_redirected_to edit_thing_path(@external_content)
    end

    test 'edit_by_external_key responds with not_found for unknown external key' do
      get "/things/external/#{@external_system.id}/missing-external-key/edit"

      assert_response :not_found
    end

    test 'split_view renders edit view with split source' do
      get split_view_thing_path(@content, source_id: @source.id, source_locale: 'de')

      assert_response :success
      assert_includes response.body, @source.id
    end

    test 'compare renders diff view for two contents' do
      get compare_things_path, params: { id: @content.id, source_id: @source.id }

      assert_response :success
      assert_includes response.body, @content.id
    end

    test 'compare without source redirects back with alert' do
      get compare_things_path, params: { id: @content.id }, headers: { referer: thing_path(@content) }

      assert_redirected_to thing_path(@content)
      assert_equal I18n.t('controllers.error.no_source', locale: DataCycleCore.ui_locales.first), flash[:alert]
    end

    # Redmine #52364: content_block is a translatable embedded attribute, whose diff
    # HistoryHelper#changes_by_mode raised on once compare marked it irrelevant.
    test 'compare shows changes of translatable attributes in a locale both contents share' do
      content = I18n.with_locale(:en) { create_content('Strukturierter Artikel', { name: 'CompareSharedLocaleContent', content_block: [{ name: 'CompareSharedLocaleContentBlock' }] }) }
      source = create_content('Strukturierter Artikel', { name: 'CompareSharedLocaleSource', content_block: [{ name: 'CompareSharedLocaleSourceBlock' }] })
      I18n.with_locale(:en) { source.set_data_hash(data_hash: { name: 'CompareSharedLocaleSourceEn' }, partial_update: true) }

      get compare_things_path, params: { id: content.id, source_id: source.id }

      assert_response :success
      assert_select '.detail-type.name.has-changes.edit', text: /CompareSharedLocaleSourceEn/
      assert_select '.has-changes.irrelevant', count: 0
    end

    test 'compare marks translatable attributes irrelevant for contents without a shared locale' do
      content = create_content('Strukturierter Artikel', { name: 'CompareOtherLocaleContent', content_block: [{ name: 'CompareOtherLocaleContentBlock' }] })
      source = I18n.with_locale(:en) { create_content('Strukturierter Artikel', { name: 'CompareOtherLocaleSource', content_block: [{ name: 'CompareOtherLocaleSourceBlock' }] }) }

      get compare_things_path, params: { id: content.id, source_id: source.id }

      assert_response :success
      assert_select '.detail-type.name.has-changes.irrelevant', text: /CompareOtherLocaleSource/
      assert_select '.detail-type.content_block.has-changes.irrelevant', text: /CompareOtherLocaleSourceBlock/
      assert_select '.has-changes.remove', count: 0
    end

    # Redmine #26450
    test 'compare marks an attribute whose diff raises as not comparable' do
      with_diff_raising_for('tags') do
        assert_error_reported(RuntimeError) { get compare_things_path, params: { id: @content.id, source_id: @source.id } }
      end

      assert_response :success
      assert_select '.detail-type.name.has-changes.edit', text: /ContentsControllerSource/
      assert_select '.detail-type.tags.has-changes.not-comparable', text: /#{I18n.t('history.not_comparable', locale: DataCycleCore.ui_locales.first)}/
    end

    test 'remove_locks destroys existing content lock' do
      @lock_content.create_lock(user: User.find_by(email: 'tester@datacycle.at'))

      assert_predicate @lock_content.reload.lock, :present?

      delete remove_locks_thing_path(@lock_content), headers: { referer: thing_path(@lock_content) }

      assert_redirected_to thing_path(@lock_content)
      assert_equal I18n.t('controllers.success.removed_lock', locale: DataCycleCore.ui_locales.first), flash[:success]
      assert_nil @lock_content.reload.lock
    end

    test 'clear_cache invalidates content cache and redirects back' do
      cache_valid_since = @content.cache_valid_since

      delete clear_cache_thing_path(@content), headers: { referer: thing_path(@content) }

      assert_redirected_to thing_path(@content)
      assert_predicate @content.reload.cache_valid_since, :present?
      assert_not_equal cache_valid_since, @content.reload.cache_valid_since
    end

    test 'destroy_auto_translate destroys content with only manual translations' do
      content = DataCycleCore::TestPreparations.create_content(template_name: 'Übersetzung', data_hash: { name: 'AutoTranslateThing' })
      translation = content.translations.first
      translation.update_columns(content: (translation.content || {}).merge('translation_type' => 'manual'))

      delete destroy_auto_translate_thing_path(content), headers: { referer: thing_path(content) }

      assert_response :redirect
      assert_not DataCycleCore::Thing.exists?(content.id)
    end

    test 'trigger_webhooks without permission redirects with alert' do
      post trigger_webhooks_thing_path(@content, webhook_action: 'update'), headers: { referer: thing_path(@content) }

      assert_redirected_to root_path
      assert_predicate flash[:alert], :present?
    end

    test 'trigger_webhooks rejects an external_system_id the content is not synced with' do
      sign_in(User.find_by(email: 'system_admin@datacycle.at'))
      foreign_id = DataCycleCore::ExternalSystem.first.id

      post trigger_webhooks_thing_path(@content, webhook_action: 'update', external_system_id: foreign_id), headers: { referer: thing_path(@content) }

      assert_redirected_to root_path
      assert_predicate flash[:alert], :present?
    end

    test 'trigger_webhooks accepts an external_system_id the content is synced with' do
      sign_in(User.find_by(email: 'system_admin@datacycle.at'))
      content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'WebhookTriggerArtikel' })
      external_system = DataCycleCore::ExternalSystem.find_by(name: 'Local-System')
      content.add_external_system_data(external_system, { 'key' => 'value' }, 'success', 'export')

      post trigger_webhooks_thing_path(content, webhook_action: 'update', external_system_id: external_system.id), headers: { referer: thing_path(content) }

      assert_redirected_to thing_path(content)
      assert_predicate flash[:success], :present?
    end
  end
end
