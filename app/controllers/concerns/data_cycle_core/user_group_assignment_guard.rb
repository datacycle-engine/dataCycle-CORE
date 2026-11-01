# frozen_string_literal: true

module DataCycleCore
  # A user group carries permissions and shares, so changing a user's groups takes :set_user_groups
  # on that user, in the user form and the user group form alike. Joining a group also hands out what
  # it grants (UserGroup#permissions), so putting a user into or taking them out of a group that grants
  # any takes the right to give a group those permissions as well (Ability#can_grant_user_group_permissions?).
  module UserGroupAssignmentGuard
    private

    # key?, not present?: leaving a group can lift a forced user filter on its members (UsersByUserGroup)
    def authorize_user_group_assignment!(user, attributes)
      return unless attributes.key?(:user_group_ids)

      authorize! :set_user_groups, user

      stored_ids = user.new_record? ? [] : user.user_group_ids
      requested_ids = Array.wrap(attributes[:user_group_ids]).compact_blank
      DataCycleCore::UserGroup.where(id: (requested_ids - stored_ids) | (stored_ids - requested_ids)).find_each do |user_group|
        next if current_ability.can_grant_user_group_permissions?(user_group.permissions)

        raise CanCan::AccessDenied.new(nil, :update, user_group)
      end
    end

    # The user group form's side: what the group grants is authorized with the group itself
    # (UserGroupsWithinOwnPermissions), which leaves the users it puts in or takes out.
    def authorize_user_group_members!(user_group, attributes)
      return unless attributes.key?(:user_ids)

      stored_ids = user_group.new_record? ? [] : user_group.user_ids
      requested_ids = Array.wrap(attributes[:user_ids]).compact_blank
      DataCycleCore::User.where(id: (requested_ids - stored_ids) | (stored_ids - requested_ids)).find_each do |user|
        authorize! :set_user_groups, user
      end
    end
  end
end
