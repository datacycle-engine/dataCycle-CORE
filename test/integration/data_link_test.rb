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

      sign_in(data_link.receiver)

      get data_link_path(data_link)

      assert_redirected_to edit_thing_path(@content)
      follow_redirect!

      get edit_polymorphic_path(readonly_content)

      assert_equal I18n.t('unauthorized.manage.all', locale: DataCycleCore.ui_locales.first), flash[:alert]
      assert_redirected_to user_path(data_link.receiver)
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

      sign_in(data_link.receiver)

      get data_link_path(data_link)

      assert_redirected_to edit_thing_path(@content)
      follow_redirect!

      get edit_polymorphic_path(readonly_content)

      assert_equal I18n.t('unauthorized.manage.all', locale: DataCycleCore.ui_locales.first), flash[:alert]
      assert_redirected_to user_path(data_link.receiver)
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

    test 'opening an external link while signed out sends everyone to the login' do
      super_admin_link = DataCycleCore::DataLink.create!(item: @content, creator: @current_user, receiver: User.find_by(email: 'admin@datacycle.at'), permissions: 'write')

      logout

      [@data_link, super_admin_link].each do |data_link|
        get data_link_path(data_link)

        assert_redirected_to new_user_session_path
      end
    end

    test 'a link opened while signed out leads to its item once the receiver has signed in' do
      logout

      get data_link_path(@data_link)
      post user_session_path, params: { user: { email: @data_link.receiver.email, password: 'vdr5pmx@juv9BMJ6ujt' } }

      assert_redirected_to data_link_path(@data_link)
      follow_redirect!

      assert_redirected_to edit_thing_path(@content)
    end

    test 'saving and sending an external link to a new receiver mails the link, with the creator in CC, and how to set a password' do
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

      link_mail = mails.find { |mail| mail.cc.present? }

      assert_equal [[data_link.receiver.email]] * 2, mails.map(&:to)
      assert_equal [@current_user.email], link_mail.cc
      assert_includes link_mail.html_part.decoded, "/data_links/#{data_link.id}"
    end

    test 'saving an external link without sending it mails a new receiver only how to set a password' do
      user = DataCycleCore::TestPreparations.load_dummy_data_hash('users', 'data_link_user').merge({ confirmed_at: 1.day.ago })

      mails = capture_emails do
        post data_links_path, params: {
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

      receiver = DataCycleCore::User.find_by(email: user['email'])

      assert_equal [[receiver.email]], mails.map(&:to)
      assert_equal I18n.t('devise.mailer.set_password_instructions.subject', locale: receiver.ui_locale), mails.sole.subject
    end

    test 'a new guest receiver gets how to set a password in the locale their link sets' do
      user = DataCycleCore::TestPreparations.load_dummy_data_hash('users', 'data_link_user').merge({ confirmed_at: 1.day.ago })

      mails = capture_emails do
        post data_links_path, params: {
          data_link: {
            receiver: user,
            permissions: 'read',
            locale: 'en',
            item_id: @content.id,
            item_type: @content.class.base_class.name
          }
        }, headers: {
          referer: polymorphic_url(@content)
        }
      end

      assert_equal I18n.t('devise.mailer.set_password_instructions.subject', locale: 'en'), mails.sole.subject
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

      sign_in(data_link.receiver)

      get data_link_path(data_link)

      assert_redirected_to polymorphic_path(watch_list)
      follow_redirect!

      get edit_polymorphic_path(watch_list_content)

      assert_response :success
    end

    test 'set external link to readonly after finishing' do
      sign_in(@data_link.receiver)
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

    test 'the receiver gets the text file of a link inline, an svg one as a download' do
      sign_in(@data_link.receiver)
      get get_text_file_data_link_path(@data_link)

      assert_response :success
      assert_match(/\Ainline;/, response.header['Content-Disposition'])

      svg_upload = { text_file: { format: ['svg'] } }.with_indifferent_access
      svg = DataCycleCore.stub(:uploader_validations, svg_upload) { upload_text_file 'test.svg' }
      @data_link.update_column(:asset_id, svg.id)
      get get_text_file_data_link_path(@data_link)

      assert_response :success
      assert_equal 'image/svg+xml', response.header['Content-Type']
      assert_match(/\Aattachment;/, response.header['Content-Disposition'])
    end
  end
end
