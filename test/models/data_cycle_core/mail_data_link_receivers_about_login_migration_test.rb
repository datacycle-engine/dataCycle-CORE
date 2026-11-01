# frozen_string_literal: true

require 'test_helper'
require DataCycleCore::Engine.root.join('db', 'data_migrate', '20260929120000_mail_data_link_receivers_about_login')

module DataCycleCore
  class MailDataLinkReceiversAboutLoginMigrationTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include ActionMailer::TestHelper

    before(:all) do
      @content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'Login Notice Article' })
      @creator = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
      @guest = DataCycleCore::User.find_by(email: 'guest@datacycle.at')
    end

    setup do
      DataCycleCore::DataLink.delete_all
    end

    def migrate_in(env)
      Rails.stub(:env, ActiveSupport::StringInquirer.new(env)) { MailDataLinkReceiversAboutLogin.new.up }
    end

    def link_for(receiver, seen_at: 1.day.ago, **)
      DataCycleCore::DataLink.create!(item: @content, creator: @creator, receiver:, permissions: 'read', **).tap { |data_link| data_link.update_columns(seen_at:) }
    end

    test 'a guest gets one mail listing the valid links they opened in the past month, most recent first' do
      older = link_for(@guest, seen_at: 3.weeks.ago)
      newer = link_for(@guest, seen_at: 1.day.ago)

      assert_enqueued_emails(1) do
        assert_enqueued_email_with DataCycleCore::DataLinkMailer, :mail_login_required, args: [@guest, [newer.id, older.id]], queue: DataCycleCore::MailDeliveryJob.queue_name do
          migrate_in('production')
        end
      end
    end

    test 'a receiver of another role gets the mail too, since the links signed in more than guests' do
      super_admin = DataCycleCore::User.find_by(email: 'admin@datacycle.at')
      data_link = link_for(super_admin)

      assert_enqueued_email_with DataCycleCore::DataLinkMailer, :mail_login_required, args: [super_admin, [data_link.id]], queue: DataCycleCore::MailDeliveryJob.queue_name do
        migrate_in('production')
      end
    end

    test 'invalid links, links opened over a month ago or never, and external receivers are left alone' do
      external_guest = DataCycleCore::User.create!(email: 'external-guest@example.com', given_name: 'External', family_name: 'Guest', password: Devise.friendly_token, external: true, role: @guest.role)

      link_for(@guest, valid_until: 1.day.ago)
      link_for(@guest, seen_at: 2.months.ago)
      link_for(@guest, seen_at: nil)
      link_for(external_guest)

      assert_no_enqueued_emails { migrate_in('production') }
    end

    test 'nothing is mailed outside production' do
      link_for(@guest)

      assert_no_enqueued_emails { migrate_in('staging') }
    end
  end
end
