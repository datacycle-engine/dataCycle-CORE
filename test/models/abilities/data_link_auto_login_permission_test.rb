# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Abilities
    # #52010: a data link signs its receiver in without a password, so only guests - accounts that
    # exist through the links they received - may be signed in that way. A manage grant on
    # DataCycleCore::DataLink would silently include auto_login, as it did for super_admin.
    class DataLinkAutoLoginPermissionTest < DataCycleCore::TestCases::ActiveSupportTestCase
      def link_received_by(role_name)
        role = DataCycleCore::Role.find_by(name: role_name)

        assert_not_nil role, "role #{role_name} is missing from the test database"

        DataCycleCore::DataLink.new(receiver: DataCycleCore::User.new(id: SecureRandom.uuid, role:))
      end

      test 'a guest may be signed in by a data link it received' do
        data_link = link_received_by('guest')

        assert data_link.receiver.can?(:auto_login, data_link)
      end

      test 'every other role may not be signed in by a data link it received' do
        (DataCycleCore::Role.pluck(:name) - ['guest']).each do |role_name|
          data_link = link_received_by(role_name)

          assert_not data_link.receiver.can?(:auto_login, data_link), "#{role_name} must not be signed in by a data link"
        end
      end
    end
  end
end
