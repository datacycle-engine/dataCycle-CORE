# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class DataLinkUpdateTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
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

    test 'update external link for content' do
      patch data_link_path(@data_link), params: {
        data_link: {
          valid_from: Time.zone.now,
          valid_until: Time.zone.tomorrow,
          comment: 'Testkommentar 2'
        }
      }, headers: {
        referer: polymorphic_url(@content)
      }
      follow_redirect!

      @data_link.reload

      assert @content.data_links.includes(:receiver).find_by(users: { email: @data_link.receiver.email })
      assert_equal 'Testkommentar 2', @data_link.comment
    end

    test 'update ignores a submitted creator' do
      patch data_link_path(@data_link), params: {
        data_link: {
          creator_id: User.find_by(email: 'admin@datacycle.at').id,
          comment: 'Testkommentar 3'
        }
      }, headers: {
        referer: polymorphic_url(@content)
      }

      @data_link.reload

      assert_equal 'Testkommentar 3', @data_link.comment
      assert_equal @current_user, @data_link.creator
    end

    test 'update refuses a permission the creator is not entitled to grant' do
      standard = DataCycleCore::User.where(email: 'data_link_standard@datacycle.at').first_or_create({
        given_name: 'Standard',
        family_name: 'Creator',
        password: Devise.friendly_token,
        confirmed_at: 1.day.ago,
        role_id: DataCycleCore::Role.find_by(name: 'standard')&.id
      })
      data_link = DataCycleCore::DataLink.create!(item: @content, creator: standard, receiver: @data_link.receiver, permissions: 'read')
      receiver_locale = data_link.receiver.ui_locale

      sign_out(@current_user)
      sign_in(standard)

      patch data_link_path(data_link), params: {
        data_link: {
          permissions: 'download',
          locale: 'en'
        }
      }, headers: {
        referer: polymorphic_url(@content)
      }

      data_link.reload

      assert_equal I18n.t('controllers.error.no_permission', locale: DataCycleCore.ui_locales.first), flash[:alert]
      assert_equal 'read', data_link.permissions
      assert_equal receiver_locale, data_link.receiver.ui_locale
    end

    test 'lock external link' do
      delete data_link_path(@data_link), params: {}, headers: {
        referer: thing_url(@content)
      }

      assert_redirected_to thing_path(@content)
      follow_redirect!

      logout

      get data_link_path(@data_link)

      assert_redirected_to unauthorized_exception_path

      sign_in(@data_link.receiver)
      get get_text_file_data_link_path(@data_link)

      assert_redirected_to user_path(@data_link.receiver)
    end

    test 'unlock external link' do
      @data_link.update(valid_until: 1.minute.ago)

      patch unlock_data_link_path(@data_link), params: {}, headers: {
        referer: thing_url(@content)
      }

      assert_redirected_to thing_path(@content)
      follow_redirect!

      assert_nil @data_link.reload.valid_until

      logout

      get data_link_path(@data_link)

      assert_redirected_to new_user_session_path

      sign_in(@data_link.receiver)
      get get_text_file_data_link_path(@data_link)

      assert_response :success
    end

    test 'a link serves its text file only to its signed-in receiver, not even to its creator' do
      get get_text_file_data_link_path(@data_link)

      assert_redirected_to root_path
      assert_predicate flash[:alert], :present?

      logout
      get get_text_file_data_link_path(@data_link)

      assert_redirected_to new_user_session_path

      sign_in(@data_link.receiver)
      get get_text_file_data_link_path(@data_link)

      assert_response :success
    end

    test 'can only edit owned data_links' do
      user = DataCycleCore::User.where(email: 'normal_admin@datacycle.at').first_or_create({
        given_name: 'normal',
        family_name: 'admin',
        password: Devise.friendly_token,
        confirmed_at: 1.day.ago,
        role_id: DataCycleCore::Role.find_by(name: 'admin')&.id
      })

      sign_in(user)

      patch data_link_path(@data_link), params: {
        data_link: {
          comment: 'hahaha, i hacked the link'
        }
      }, headers: {
        referer: thing_url(@content)
      }

      assert_redirected_to root_path
      assert_equal I18n.t('unauthorized.manage.all', locale: DataCycleCore.ui_locales.first), flash[:alert]
      assert_nil @data_link.reload.comment
    end
  end
end
