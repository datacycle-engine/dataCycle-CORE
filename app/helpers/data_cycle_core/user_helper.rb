# frozen_string_literal: true

module DataCycleCore
  module UserHelper
    def user_additional_tile_attribute_value(key, value)
      return value unless value.acts_like?(:time) || key.end_with?('_at')
      return value if (v = value.try(:in_time_zone)).blank?

      l(v, locale: active_ui_locale, format: :edit)
    end

    def user_edit_roles(user)
      roles = DataCycleCore::Role.accessible_by(current_ability).order(:rank).to_a
      roles << user.role unless user.role.nil? || roles.include?(user.role)
      roles.sort_by!(&:rank)

      roles.map { |role| role.to_select_option(active_ui_locale).to_option_for_select }
    end

    # @return [Array<DataCycleCore::UserGroup>] the user groups the current user may put a user into or take them out
    #   of, given :set_user_groups on that user (UserGroupAssignmentGuard)
    def user_edit_user_groups
      DataCycleCore::UserGroup.all.select { |user_group| current_ability.can_grant_user_group_permissions?(user_group.permissions) }
    end

    # Read from the members as loaded, not queried again: an edit form re-rendered after a failed update
    # shows the members it was sent.
    #
    # @param user_group [DataCycleCore::UserGroup]
    # @return [Array<DataCycleCore::User>] the members the current user may take out of the user group, given
    #   :set_user_groups on each of them (UserGroupAssignmentGuard)
    def user_group_edit_users(user_group)
      users = user_group.users.to_a
      DataCycleCore::PreloadService.preload(users, :role)

      users.select { |user| can?(:set_user_groups, user) }
    end

    # Deleting a user group takes every member out of it (UserGroupAssignmentGuard).
    #
    # @param user_group [DataCycleCore::UserGroup]
    # @return [Boolean]
    def user_group_destroyable?(user_group)
      can?(:destroy, user_group) && user_group.users.all? { |user| can?(:set_user_groups, user) }
    end

    # The permissions the current user may give the members of a user group: those of the
    # UserGroupPermission feature and those the AI cockpit and the user API let a user group grant.
    #
    # @return [Array<Array(String, String)>] label and permission key
    def user_group_permission_options
      options = DataCycleCore::Feature::UserGroupPermission.enabled? ? DataCycleCore::Feature::UserGroupPermission.ability_selection(self) : []

      options + [DataCycleCore::Feature::AiCockpit, DataCycleCore::Feature::UserApi]
        .select(&:enabled?)
        .flat_map(&:user_group_permissions)
        .select { |key| current_ability.can_grant_user_group_permissions?([key]) }
        .map { |key| [t("abilities.model_names.#{key}", locale: active_ui_locale), key] }
    end
  end
end
