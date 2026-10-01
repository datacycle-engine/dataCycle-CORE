# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class DataLinkMailerTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include ActionMailer::TestHelper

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

    test 'mail_link builds a data link mail to the receiver only' do
      mail = DataCycleCore.stub(:data_link_bcc, 'archive@example.com') do
        DataCycleCore::DataLinkMailer.mail_link(@data_link, 'https://example.com/link').message
      end

      assert_equal [@receiver.email], mail.to
      assert_nil mail.cc
      assert_nil mail.bcc
      assert_predicate mail.subject, :present?
    end

    test 'mail_link_copy sends the creator and data_link_bcc a copy without the link' do
      mail = DataCycleCore.stub(:data_link_bcc, 'archive@example.com') do
        DataCycleCore::DataLinkMailer.mail_link_copy(@data_link).message
      end
      body = mail.html_part.decoded

      assert_equal [@creator.email], mail.to
      assert_equal ['archive@example.com'], mail.bcc
      assert_includes body, @receiver.email
      assert_not_includes body, "/data_links/#{@data_link.id}"
    end

    test 'only the receiver mail links the text file, whose url carries the link id' do
      data_link = DataCycleCore::DataLink.create!(item: @watch_list, creator: @creator, receiver: @receiver, permissions: 'read', text_file: upload_text_file('test.pdf'))
      receiver_body = DataCycleCore::DataLinkMailer.mail_link(data_link, 'https://example.com/link').message.html_part.decoded
      copy_body = DataCycleCore::DataLinkMailer.mail_link_copy(data_link).message.html_part.decoded

      assert_includes receiver_body, "/data_links/#{data_link.id}/get_text_file"
      assert_includes copy_body, data_link.text_file.name
      assert_not_includes copy_body, "/data_links/#{data_link.id}"
    end

    test 'mail_link_copy sends a link the creator shared with themselves only to data_link_bcc' do
      data_link = DataCycleCore::DataLink.create!(item: @watch_list, creator: @creator, receiver: @creator, permissions: 'read')
      mail = DataCycleCore.stub(:data_link_bcc, 'archive@example.com') do
        DataCycleCore::DataLinkMailer.mail_link_copy(data_link).message
      end

      assert_nil mail.to
      assert_equal ['archive@example.com'], mail.bcc
    end

    test 'mail_link_copy sends nothing for a self-share without data_link_bcc' do
      data_link = DataCycleCore::DataLink.create!(item: @watch_list, creator: @creator, receiver: @creator, permissions: 'read')

      assert_instance_of ActionMailer::Base::NullMail, DataCycleCore::DataLinkMailer.mail_link_copy(data_link).message
    end

    test 'delivering mail_link or mail_external_link enqueues the copy' do
      assert_enqueued_email_with DataCycleCore::DataLinkMailer, :mail_link_copy, args: [@data_link], queue: DataCycleCore::MailDeliveryJob.queue_name do
        DataCycleCore::DataLinkMailer.mail_link(@data_link, 'https://example.com/link').deliver_now
      end

      assert_enqueued_email_with DataCycleCore::DataLinkMailer, :mail_link_copy, args: [@data_link], queue: DataCycleCore::MailDeliveryJob.queue_name do
        DataCycleCore::DataLinkMailer.mail_external_link(@data_link, 'https://example.com/link', nil, {}).deliver_now
      end
    end

    test 'delivering the copy enqueues no further copy' do
      assert_no_enqueued_emails do
        DataCycleCore::DataLinkMailer.mail_link_copy(@data_link).deliver_now
      end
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

    test 'both mails name the kind of item they share' do
      receiver_body = DataCycleCore::DataLinkMailer.mail_link(@data_link, 'https://example.com/link').message.html_part.decoded
      copy_body = DataCycleCore::DataLinkMailer.mail_link_copy(@data_link).message.html_part.decoded

      assert_includes receiver_body, 'hat die Inhaltssammlung “'
      assert_includes copy_body, 'hat die Inhaltssammlung “'
    end
  end
end
