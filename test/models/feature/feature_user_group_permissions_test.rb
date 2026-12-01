# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # A feature's user group permissions (Feature::Base.user_group_permissions) hold whatever the member's
  # role, so the role files hand each of them out only to whoever holds it already: admin.yml's and
  # super_admin.yml's user_group_edit_actions have to name every one.
  class FeatureUserGroupPermissionsTest < DataCycleCore::TestCases::ActiveSupportTestCase
    test 'every permission a user group grants through a feature is one an admin or super admin hands out only while holding it' do
      permissions = DataCycleCore::Abilities::PermissionsList.list
        .filter_map { |permission| permission[:definition].try(:feature) }
        .uniq
        .flat_map(&:user_group_permissions)

      assert_not_empty permissions

      ['admin', 'super_admin'].product(permissions).each do |role, permission|
        editor = build_throwaway_user(role_id: DataCycleCore::Role.find_by!(name: role).id, email: "user_group_permissions_#{SecureRandom.hex(6)}@datacycle.at")
        user_group = DataCycleCore::UserGroup.new(permissions: [permission])

        assert_not DataCycleCore::Ability.new(editor).can?(:update, user_group), "#{role} without #{permission}"

        DataCycleCore::UserGroup.create!(name: "#{permission} #{SecureRandom.hex(4)}", permissions: [permission], users: [editor])

        assert DataCycleCore::Ability.new(editor.reload).can?(:update, user_group), "#{role} with #{permission}"
      end
    end
  end
end
