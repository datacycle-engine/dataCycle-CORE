# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class DataLinkReceiverInvitationTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include ActionMailer::TestHelper

    before(:all) do
      @content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'Receiver Invitation Article' })
      @creator = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
    end

    def create_receiver(**)
      DataCycleCore::User.create!(email: "receiver-#{SecureRandom.hex(4)}@example.com", given_name: 'New', family_name: 'Receiver', password: SecureRandom.hex, role: DataCycleCore::Role.find_by(rank: 0), **)
    end

    def share_with(receiver)
      DataCycleCore::DataLink.create!(item: @content, creator: @creator, receiver:, permissions: 'read')
    end

    test 'a link mails a receiver who has never signed in how to set a password' do
      receiver = create_receiver
      mails = capture_emails { share_with(receiver) }

      assert_equal [[receiver.email]], mails.map(&:to)
      assert_equal I18n.t('devise.mailer.set_password_instructions.subject', locale: receiver.ui_locale), mails.sole.subject
    end

    test 'the mail takes the layout a flow set on the receiver before creating the link' do
      receiver = create_receiver
      receiver.mailer_layout = 'branded_mailer'
      mail = capture_emails { share_with(receiver) }.sole

      assert_includes (mail.html_part || mail).body.decoded, 'branded-mailer-layout'
    end

    test 'a receiver who has signed in before gets no mail' do
      receiver = create_receiver(sign_in_count: 1)

      assert_no_emails { share_with(receiver) }
    end

    test 'an external receiver gets no mail' do
      receiver = create_receiver(external: true)

      assert_no_emails { share_with(receiver) }
    end

    test 'another link sends no second mail while the first one is valid, but one after it expired' do
      receiver = create_receiver
      share_with(receiver)

      assert_no_emails { share_with(receiver) }

      receiver.update_columns(reset_password_sent_at: (Devise.reset_password_within + 1.minute).ago)

      assert_emails(1) { share_with(receiver) }
    end

    test 'the invite is sent right away, so its token never sits in a queued job' do
      receiver = create_receiver

      assert_no_enqueued_emails { share_with(receiver) }
      assert_equal I18n.t('devise.mailer.set_password_instructions.subject', locale: receiver.ui_locale), ActionMailer::Base.deliveries.last.subject
    end

    test 'a relay error is reported instead of failing the link' do
      receiver = create_receiver

      assert_error_reported(Net::SMTPServerBusy) do
        receiver.stub(:send_devise_notification, ->(*) { raise Net::SMTPServerBusy, 'relay busy' }) { share_with(receiver) }
      end

      assert DataCycleCore::DataLink.exists?(receiver:)
    end
  end
end
