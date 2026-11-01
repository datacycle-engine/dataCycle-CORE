# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class UserGroupAssignmentTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    setup do
      sign_in(User.find_by(email: 'tester@datacycle.at'))
    end

    test 'update refuses a user who puts themselves into a user group without set_user_groups' do
      user = build_throwaway_user(role_id: Role.find_by(name: 'guest').id)
      sign_in(user)

      assert user.can?(:update, user)
      assert_not user.can?(:set_user_groups, user)

      patch user_path(user), params: { user: { user_group_ids: [fixture_user_group.id] } }

      assert_response :redirect
      assert_empty user.reload.user_group_ids
    end

    test 'update refuses a user who takes themselves out of their user groups without set_user_groups' do
      user = build_throwaway_user(role_id: Role.find_by(name: 'guest').id, user_group_ids: [fixture_user_group.id])
      sign_in(user)

      patch user_path(user), params: { user: { user_group_ids: [''] } }

      assert_response :redirect
      assert_equal [fixture_user_group.id], user.reload.user_group_ids
    end

    test 'update sets the user groups a user with set_user_groups picks' do
      user = build_throwaway_user(role_id: Role.find_by(name: 'guest').id)

      patch user_path(user), params: { user: { user_group_ids: [fixture_user_group.id] } }

      assert_equal [fixture_user_group.id], user.reload.user_group_ids
    end

    test 'create_user refuses user groups without set_user_groups' do
      email = "throwaway_#{Time.now.getutc.to_f}@datacycle.at"
      ability = Class.new { include CanCan::Ability }.new.tap { |a| a.can(:create_user, User) }

      DataCycleCore::Ability.stub(:new, ability) do
        post create_user_users_path, params: {
          user: { email:, given_name: 'User', family_name: 'Groups', password: Devise.friendly_token, user_group_ids: [fixture_user_group.id] }
        }
      end

      assert_response :redirect
      assert_nil User.find_by(email:)
    end

    test 'update puts a user into user groups that grant no permissions with set_user_groups alone' do
      user = build_throwaway_user(role_id: Role.find_by(name: 'guest').id)

      assert_empty [fixture_user_group, administrators].flat_map(&:permissions)

      DataCycleCore::Ability.stub(:new, test_user_group_editor) do
        patch user_path(user), params: { user: { user_group_ids: [fixture_user_group.id, administrators.id] } }
      end

      assert_equal [fixture_user_group.id, administrators.id].sort, user.reload.user_group_ids.sort
    end

    test 'update refuses to put a user into a user group whose permissions the editor may not give' do
      user = build_throwaway_user(role_id: Role.find_by(name: 'guest').id)

      DataCycleCore::Ability.stub(:new, test_user_group_editor) do
        patch user_path(user), params: { user: { user_group_ids: [fixture_user_group.id, granting_user_group.id] } }
      end

      assert_response :redirect
      assert_empty user.reload.user_group_ids
    end

    test 'update refuses to take a user out of a user group whose permissions the editor may not give' do
      user = build_throwaway_user(role_id: Role.find_by(name: 'guest').id, user_group_ids: [granting_user_group.id])

      DataCycleCore::Ability.stub(:new, test_user_group_editor) do
        patch user_path(user), params: { user: { user_group_ids: [fixture_user_group.id] } }
      end

      assert_response :redirect
      assert_equal [granting_user_group.id], user.reload.user_group_ids
    end

    test 'update keeps a user in a user group whose permissions the editor may not give and changes the others' do
      user = build_throwaway_user(role_id: Role.find_by(name: 'guest').id, user_group_ids: [granting_user_group.id])

      DataCycleCore::Ability.stub(:new, test_user_group_editor) do
        patch user_path(user), params: { user: { user_group_ids: [granting_user_group.id, fixture_user_group.id] } }
      end

      assert_equal [granting_user_group.id, fixture_user_group.id].sort, user.reload.user_group_ids.sort
    end

    test 'create_user refuses a user group whose permissions the editor may not give' do
      email = "throwaway_#{Time.now.getutc.to_f}@datacycle.at"

      DataCycleCore::Ability.stub(:new, test_user_group_editor.tap { |a| a.can(:create_user, User) }) do
        post create_user_users_path, params: {
          user: { email:, given_name: 'User', family_name: 'Groups', password: Devise.friendly_token, user_group_ids: [granting_user_group.id] }
        }
      end

      assert_response :redirect
      assert_nil User.find_by(email:)
    end

    test 'the users form offers the user groups the editor may put a user into' do
      user = build_throwaway_user(role_id: Role.find_by(name: 'guest').id)
      granting_user_group

      DataCycleCore::Ability.stub(:new, test_user_group_editor) do
        get edit_user_path(user)
      end

      assert_response :success
      assert_select "select[name='user[user_group_ids][]'] option[value='#{fixture_user_group.id}']"
      assert_select "select[name='user[user_group_ids][]'] option[value='#{granting_user_group.id}']", count: 0
    end

    test 'validate leaves the user groups of a saved user unchanged' do
      user = build_throwaway_user(role_id: Role.find_by(name: 'guest').id, user_group_ids: [fixture_user_group.id])
      sign_in(user)

      post validate_user_path(user), params: { user: { user_group_ids: [UserGroup.find_by!(name: 'Administrators').id] } }

      assert_response :success
      assert_equal [fixture_user_group.id], user.reload.user_group_ids
    end

    test 'the user group form refuses to put a user into a user group without set_user_groups on them' do
      assert_not User.find_by(email: 'tester@datacycle.at').can?(:set_user_groups, super_admin)

      patch user_group_path(fixture_user_group), params: { user_group: { name: fixture_user_group.name, user_ids: [super_admin.id] } }

      assert_response :redirect
      assert_empty fixture_user_group.reload.user_ids
    end

    test 'the user group form refuses to take a user out of a user group without set_user_groups on them' do
      patch user_group_path(administrators), params: { user_group: { name: administrators.name, user_ids: [''] } }

      assert_response :redirect
      assert_equal [super_admin.id], administrators.reload.user_ids
    end

    test 'the user group form keeps the members the editor may not take out, and changes the others' do
      guest = User.find_by(email: 'guest@datacycle.at')

      get edit_user_group_path(administrators)

      assert_select "select[name='user_group[user_ids][]'] option[value='#{super_admin.id}']", count: 0
      assert_select "input[type=hidden][name='user_group[user_ids][]'][value='#{super_admin.id}']"

      patch user_group_path(administrators), params: { user_group: { name: administrators.name, user_ids: ['', super_admin.id, guest.id] } }

      assert_equal [super_admin.id, guest.id].sort, administrators.reload.user_ids.sort
    end

    test 'the user group form re-rendered after a failed update offers the members it was sent' do
      guest = User.find_by(email: 'guest@datacycle.at')

      patch user_group_path(administrators), params: { user_group: { name: ' ', user_ids: ['', super_admin.id, guest.id] } }

      assert_response :success
      assert_select "select[name='user_group[user_ids][]'] option[value='#{guest.id}'][selected]"
      assert_select "input[type=hidden][name='user_group[user_ids][]'][value='#{guest.id}']", count: 0
      assert_select "input[type=hidden][name='user_group[user_ids][]'][value='#{super_admin.id}']"
    end

    test 'create refuses a user group with a member the editor may not put into it' do
      post create_user_groups_path, params: { user_group: { name: 'With a super admin', user_ids: [super_admin.id] } }

      assert_response :redirect
      assert_nil UserGroup.find_by(name: 'With a super admin')
    end

    test 'destroy refuses a user group with a member the editor may not take out of it' do
      user_group = administrators

      delete user_group_path(user_group)

      assert_response :redirect
      assert UserGroup.exists?(user_group.id)

      get user_groups_path
      tiles = css_select('li.grid-item').index_by { |tile| tile.at_css('.inner > .title').text.strip }

      assert_empty tiles.fetch('Administrators').css('.delete-link')
      assert_not_empty tiles.fetch('TestUserGroup').css('.delete-link')
    end

    private

    def super_admin
      User.find_by(email: 'admin@datacycle.at')
    end

    def fixture_user_group
      DataCycleCore::UserGroup.find_by(name: 'TestUserGroup')
    end

    def administrators
      DataCycleCore::UserGroup.find_by!(name: 'Administrators')
    end

    def granting_user_group
      DataCycleCore::UserGroup.find_or_create_by!(name: 'Granting user group') { |user_group| user_group.permissions = ['granted_by_the_group'] }
    end

    # may set every user's groups, but give a user group no permissions - like a project role that holds
    # :set_user_groups and no right on user groups
    def test_user_group_editor
      DataCycleCore::Ability.new(nil).tap { |ability| ability.can([:update, :set_user_groups], User) }
    end
  end
end
