# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class DataLinkMailerTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @creator = DataCycleCore::User.find_by(email: 'admin@datacycle.at')
      @receiver = DataCycleCore::User.find_by(email: 'guest@datacycle.at')
      @watch_list = DataCycleCore::WatchList.create!(full_path: 'DataLinkMailerWatchList', user: @creator)
      @content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'DataLinkMailerArticle' })
      @data_link = DataCycleCore::DataLink.create!(
        item: @watch_list,
        creator: @creator,
        receiver: @receiver,
        permissions: 'read',
        locale: 'de'
      )
      @thing_data_link = DataCycleCore::DataLink.create!(
        item: @content,
        creator: @creator,
        receiver: @receiver,
        permissions: 'read',
        locale: 'de'
      )
    end

    test 'mail_link sends the link to the receiver, with the creator in CC and data_link_bcc in BCC' do
      mail = DataCycleCore.stub(:data_link_bcc, 'archive@example.com') do
        DataCycleCore::DataLinkMailer.mail_link(@data_link, 'https://example.com/link').message
      end

      assert_equal [@receiver.email], mail.to
      assert_equal [@creator.email], mail.cc
      assert_equal ['archive@example.com'], mail.bcc
      assert_predicate mail.subject, :present?
    end

    test 'mail_link links the text file' do
      data_link = DataCycleCore::DataLink.create!(item: @watch_list, creator: @creator, receiver: @receiver, permissions: 'read', text_file: upload_text_file('test.pdf'))
      body = DataCycleCore::DataLinkMailer.mail_link(data_link, 'https://example.com/link').message.html_part.decoded

      assert_includes body, "/data_links/#{data_link.id}/get_text_file"
    end

    test 'mail_external_link builds a mail via mail_link' do
      mail = DataCycleCore::DataLinkMailer.mail_external_link(@data_link, 'https://example.com/link', 'https://example.com/help', {})

      assert_equal [@receiver.email], mail.to
      assert_predicate mail.subject, :present?
    end

    test 'mail_link derives the title from a thing item' do
      mail = DataCycleCore::DataLinkMailer.mail_link(@thing_data_link, 'https://example.com/link')

      assert_equal [@receiver.email], mail.to
      assert_predicate mail.subject, :present?
    end

    test 'mail_link names the kind of item it shares' do
      body = DataCycleCore::DataLinkMailer.mail_link(@data_link, 'https://example.com/link').message.html_part.decoded

      assert_includes body, 'hat die Inhaltssammlung “'
    end

    test 'mail_link tells its receiver how to sign in and set a first password' do
      body = DataCycleCore::DataLinkMailer.mail_link(@data_link, 'https://example.com/link').message.html_part.decoded

      assert_includes body, I18n.t('data_link_mailer.sign_in', link: I18n.t('devise.shared.links.forgot_your_password', locale: 'de'), locale: 'de')
    end

    test 'mail_link does not send an external receiver to the password page' do
      receiver = DataCycleCore::User.create!(email: 'external-data-link-receiver@example.com', given_name: 'External', family_name: 'Receiver', password: Devise.friendly_token, external: true, role: @receiver.role)
      data_link = DataCycleCore::DataLink.create!(item: @watch_list, creator: @creator, receiver:, permissions: 'read', locale: 'de')
      body = DataCycleCore::DataLinkMailer.mail_link(data_link, 'https://example.com/link').message.html_part.decoded

      assert_not_includes body, I18n.t('devise.shared.links.forgot_your_password', locale: 'de')
    end

    test 'mail_external_link tells its receiver how to sign in and set a first password' do
      body = DataCycleCore::DataLinkMailer.mail_external_link(@data_link, 'https://example.com/link').message.html_part.decoded

      assert_includes body, I18n.t('data_link_mailer.sign_in', link: I18n.t('devise.shared.links.forgot_your_password', locale: 'de'), locale: 'de')
    end

    test 'mail_login_required lists each link with who shared it and links the password page' do
      mail = DataCycleCore::DataLinkMailer.mail_login_required(@receiver, [@thing_data_link.id]).message
      body = mail.html_part.decoded

      assert_equal [@receiver.email], mail.to
      assert_includes body, 'DataLinkMailerArticle'
      assert_includes body, "/data_links/#{@thing_data_link.id}"
      assert_includes body, I18n.t('data_link_mailer.login_required.shared_by', creator: @creator.full_name, locale: @receiver.ui_locale)
      assert_includes body, DataCycleCore::Engine.routes.url_helpers.new_user_password_path
    end

    test 'mail_login_required names nobody for a link the receiver shared with themselves' do
      data_link = DataCycleCore::DataLink.create!(item: @content, creator: @receiver, receiver: @receiver, permissions: 'write')
      body = DataCycleCore::DataLinkMailer.mail_login_required(@receiver, [data_link.id]).message.html_part.decoded

      assert_includes body, 'DataLinkMailerArticle'
      assert_not_includes body, I18n.t('data_link_mailer.login_required.shared_by', creator: '', locale: @receiver.ui_locale).strip
    end
  end
end
