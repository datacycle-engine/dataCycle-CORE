# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class DataLinkReceiverLoginTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'Receiver Login Article' })
      @admin = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
      @guest = DataCycleCore::User.find_by(email: 'guest@datacycle.at')
    end

    test 'the link does not sign in a receiver ranked above its creator, whatever auto_login grants' do
      data_link = DataCycleCore::DataLink.create!(item: @content, creator: @guest, receiver: @admin, permissions: 'read')

      data_link.receiver.stub(:can?, true) do
        assert_not data_link.logs_in_receiver?
      end
    end

    test 'the link signs in a receiver ranked like its creator' do
      data_link = DataCycleCore::DataLink.create!(item: @content, creator: @guest, receiver: @guest, permissions: 'read')

      assert_predicate data_link, :logs_in_receiver?
    end

    test 'the link does not sign its receiver in once its creator is deleted' do
      creator = DataCycleCore::User.create!(email: 'deleted-data-link-creator@example.com', given_name: 'Deleted', family_name: 'Creator', password: Devise.friendly_token, confirmed_at: 1.day.ago, role: DataCycleCore::Role.find_by(name: 'standard'))
      data_link = DataCycleCore::DataLink.create!(item: @content, creator:, receiver: @guest, permissions: 'read')

      creator.destroy

      assert_not data_link.reload.logs_in_receiver?
    end
  end
end
