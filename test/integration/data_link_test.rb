# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class DataLinkTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    include Devise::Test::IntegrationHelpers
    include DataCycleCore::ActiveStorageHelper
    include Engine.routes.url_helpers
    include ActionMailer::TestHelper

    setup do
      @routes = Engine.routes
      @text_file = upload_text_file('test.pdf')

      @content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'TestArtikel' })
      @data_link = DataCycleCore::DataLink.find_or_create_by({
        item_id: @content.id,
        item_type: @content.class.base_class.name,
        asset_id: @text_file.id,
        creator_id: User.find_by(email: 'tester@datacycle.at')&.id,
        receiver_id: User.find_by(email: 'guest@datacycle.at')&.id,
        permissions: 'write'
      })
      @current_user = User.find_by(email: 'tester@datacycle.at')
      sign_in(@current_user)
    end

    test 'create new external link for content' do
      user = DataCycleCore::TestPreparations.load_dummy_data_hash('users', 'data_link_user').merge({ confirmed_at: 1.day.ago })

      readonly_content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'TestArtikel not editable' })

      post data_links_path, params: {
        data_link: {
          receiver: user,
          valid_from: Time.zone.now,
          valid_until: Time.zone.tomorrow,
          permissions: 'write',
          item_id: @content.id,
          item_type: @content.class.base_class.name,
          comment: 'Testkommentar'
        }
      }, headers: {
        referer: polymorphic_url(@content)
      }
      follow_redirect!

      data_link = @content.data_links.includes(:receiver).find_by(users: { email: user['email'] })

      assert data_link

      logout

      get data_link_path(data_link)

      assert_redirected_to edit_thing_path(@content)
      follow_redirect!

      get edit_polymorphic_path(readonly_content)

      assert_equal I18n.t('unauthorized.manage.all', locale: DataCycleCore.ui_locales.first), flash[:alert]
      assert_redirected_to unauthorized_exception_path
    end

    test 'create new external link for content and existing user' do
      @data_link.destroy
      user = User.find_by(email: 'guest@datacycle.at')
      readonly_content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'TestArtikel not editable' })

      post data_links_path, params: {
        data_link: {
          receiver: {
            id: user.id,
            email: user.email
          },
          valid_from: Time.zone.now,
          valid_until: Time.zone.tomorrow,
          permissions: 'write',
          item_id: @content.id,
          item_type: @content.class.base_class.name,
          comment: 'Testkommentar'
        }
      }, headers: {
        referer: polymorphic_url(@content)
      }
      follow_redirect!

      data_link = @content.data_links.includes(:receiver).find_by(users: { email: user['email'] })

      assert data_link

      logout

      get data_link_path(data_link)

      assert_redirected_to edit_thing_path(@content)
      follow_redirect!

      get edit_polymorphic_path(readonly_content)

      assert_equal I18n.t('unauthorized.manage.all', locale: DataCycleCore.ui_locales.first), flash[:alert]
      assert_redirected_to unauthorized_exception_path
    end

    test 'create refuses a permission the creator is not entitled to grant' do
      # standard has :create on data_links (passes load_and_authorize_resource) but no :download on
      # Thing, so allowed_permissions never offers 'download' - the server must reject it regardless
      # of what the form submits.
      standard = DataCycleCore::User.where(email: 'data_link_standard@datacycle.at').first_or_create({
        given_name: 'Standard',
        family_name: 'Creator',
        password: Devise.friendly_token,
        confirmed_at: 1.day.ago,
        role_id: DataCycleCore::Role.find_by(name: 'standard')&.id
      })

      sign_out(@current_user)
      sign_in(standard)

      assert_no_difference -> { DataCycleCore::DataLink.count } do
        post data_links_path, params: {
          data_link: {
            receiver: { email: 'data_link_download_receiver@test.com' },
            permissions: 'download',
            item_id: @content.id,
            item_type: @content.class.base_class.name
          }
        }, headers: {
          referer: polymorphic_url(@content)
        }
      end

      assert_response :redirect
      assert_equal I18n.t('controllers.error.no_permission', locale: DataCycleCore.ui_locales.first), flash[:alert]
    end

    test 'opening an external link does not sign in a super_admin receiver' do
      receiver = User.find_by(email: 'admin@datacycle.at')

      post data_links_path, params: {
        data_link: {
          receiver: { id: receiver.id },
          permissions: 'write',
          item_id: @content.id,
          item_type: @content.class.base_class.name
        }
      }, headers: {
        referer: polymorphic_url(@content)
      }

      data_link = @content.data_links.find_by(receiver:)

      assert data_link

      logout

      get data_link_path(data_link)

      assert_redirected_to edit_thing_path(@content)
      follow_redirect!

      assert_redirected_to new_user_session_path
    end

    test 'saving and sending an external link mails the link to the receiver and a copy to the creator' do
      user = DataCycleCore::TestPreparations.load_dummy_data_hash('users', 'data_link_user').merge({ confirmed_at: 1.day.ago })

      mails = capture_emails do
        post data_links_path, params: {
          send: '1',
          data_link: {
            receiver: user,
            permissions: 'read',
            item_id: @content.id,
            item_type: @content.class.base_class.name
          }
        }, headers: {
          referer: polymorphic_url(@content)
        }
      end

      data_link = @content.data_links.includes(:receiver).find_by(users: { email: user['email'] })

      assert_equal [[data_link.receiver.email], [@current_user.email]], mails.map(&:to)
      assert_includes mails.first.html_part.decoded, "/data_links/#{data_link.id}"
      assert_not_includes mails.last.html_part.decoded, "/data_links/#{data_link.id}"
    end

    test 'create new external link for watch_list' do
      user = DataCycleCore::TestPreparations.load_dummy_data_hash('users', 'data_link_user').merge({ confirmed_at: 1.day.ago })
      watch_list = DataCycleCore::TestPreparations.create_watch_list(name: 'TestWatchList')
      watch_list_content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'TestArtikel in WatchList' })
      DataCycleCore::WatchListDataHash.find_or_create_by({
        watch_list_id: watch_list.id,
        thing_id: watch_list_content.id
      })

      post data_links_path, params: {
        data_link: {
          receiver: user,
          valid_from: Time.zone.now,
          valid_until: Time.zone.tomorrow,
          permissions: 'write',
          item_id: watch_list.id,
          item_type: watch_list.class.base_class.name,
          comment: 'Testkommentar'
        }
      }, headers: {
        referer: polymorphic_url(watch_list)
      }
      follow_redirect!

      data_link = watch_list.data_links.includes(:receiver).find_by(users: { email: user['email'] })

      assert data_link

      delete remove_item_watch_list_path(watch_list), xhr: true, params: {
        thing_id: watch_list_content.id
      }, headers: {
        referer: root_url
      }

      assert_response :ok

      post add_item_watch_list_path(watch_list), xhr: true, params: {
        thing_id: watch_list_content.id
      }, headers: {
        referer: root_url
      }

      assert_response :ok

      logout

      get data_link_path(data_link)

      assert_redirected_to polymorphic_path(watch_list)
      follow_redirect!

      get edit_polymorphic_path(watch_list_content)

      assert_response :success
    end

    test 'set external link to readonly after finishing' do
      sign_out(@current_user)
      get data_link_path(@data_link)

      assert_redirected_to edit_thing_path(@content)
      follow_redirect!

      patch thing_path(@content), params: {
        thing: {
          datahash: @content.get_data_hash
        },
        finalize: true
      }, headers: {
        referer: edit_thing_url(@content)
      }

      assert_redirected_to thing_path(@content, locale: I18n.locale)
      assert_equal I18n.t('controllers.success.updated', data: @content.template_name, locale: DataCycleCore.ui_locales.first), flash[:success]
      assert_equal 'read', @data_link.reload.permissions
    end
  end
end
