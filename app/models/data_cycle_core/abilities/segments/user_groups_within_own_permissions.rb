# frozen_string_literal: true

module DataCycleCore
  module Abilities
    module Segments
      # User groups that grant, of the given permissions, only those the user holds through a user group of
      # their own (UsersByUserGroupPermission). A role restricted to them hands out no other of these
      # permissions: neither by giving a group one, nor by putting users into or taking them out of a group
      # that has one (UserGroupAssignmentGuard). A user holding only openwebui_chat may change a group that
      # grants openwebui_chat, but none that grants n8n_workflows.
      class UserGroupsWithinOwnPermissions < Base
        attr_reader :subject, :permission_keys

        # @param permission_keys [Array<String>] keys of DataCycleCore::UserGroup#permissions
        def initialize(*permission_keys)
          @subject = DataCycleCore::UserGroup
          @permission_keys = permission_keys.flatten.map(&:to_s)
        end

        # @return [Array] the SQL condition for accessible_by
        def scope
          ["NOT (COALESCE(user_groups.permissions, '[]') ?| ARRAY[:keys]::text[])", { keys: keys_not_held }]
        end

        # @param user_group [DataCycleCore::UserGroup]
        def include?(user_group, *_args)
          !Array.wrap(user_group.permissions).intersect?(keys_not_held)
        end

        # @return [Proc] the CanCan rule block, applied by PermissionsList.add_abilities_for_user
        def to_proc
          ->(*args) { include?(*args) }
        end

        private

        # as loaded with the ability, never re-read: update_user_group authorizes again after writing the change
        def keys_not_held
          permission_keys.reject { |key| user.has_user_group_permission?(key) }
        end

        def to_restrictions(**)
          to_restriction(permissions: permission_keys.map { |key| I18n.t("abilities.model_names.#{key}", locale:) }.join(', '))
        end
      end
    end
  end
end
