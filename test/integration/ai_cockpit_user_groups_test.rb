# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # The AI cockpit's permissions come with a user group (roles/common.yml). An admin or super admin
  # changes such a group, or who belongs to it, only with the permissions they hold through a user group
  # of their own (roles/admin.yml's user_group_edit_actions); a system admin always may.
  class AiCockpitUserGroupsTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    setup do
      @admin = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
      @super_admin = DataCycleCore::User.find_by(email: 'admin@datacycle.at')
      @system_admin = DataCycleCore::User.find_by(email: 'system_admin@datacycle.at')
      @cockpit_group = DataCycleCore::UserGroup.create!(name: 'AI cockpit', permissions: ['openwebui_chat', 'n8n_workflows'])
      @plain_group = DataCycleCore::UserGroup.create!(name: 'Plain group')
    end

    test 'an admin cannot give a user group the chat permission, nor change its members along with it' do
      sign_in(@admin)

      patch user_group_path(@plain_group), params: { user_group: { name: 'Plain group', user_ids: [@admin.id], permissions: ['openwebui_chat'] } }

      assert_response :redirect
      assert_empty @plain_group.reload.permissions
      assert_empty @plain_group.users
    end

    test 'an admin cannot create a user group that grants the workflow permission' do
      sign_in(@admin)

      post create_user_groups_path, params: { user_group: { name: 'Own cockpit', user_ids: [@admin.id], permissions: ['n8n_workflows'] } }

      assert_response :redirect
      assert_nil DataCycleCore::UserGroup.find_by(name: 'Own cockpit')
    end

    test 'an admin cannot change or delete a user group that grants the AI cockpit' do
      sign_in(@admin)

      patch user_group_path(@cockpit_group), params: { user_group: { name: 'AI cockpit', user_ids: [@admin.id], permissions: [''] } }
      delete user_group_path(@cockpit_group)

      assert_equal ['openwebui_chat', 'n8n_workflows'], @cockpit_group.reload.permissions
      assert_empty @cockpit_group.users
    end

    test 'an admin cannot put themselves into a user group that grants the AI cockpit' do
      sign_in(@admin)

      patch user_path(@admin), params: { user: { user_group_ids: [@cockpit_group.id] } }

      assert_response :redirect
      assert_not @admin.reload.has_user_group_permission?('openwebui_chat')
    end

    test 'an admin who holds the chat permission gives it to a user group, but not the workflow permission' do
      hold_chat_permission(@admin)
      sign_in(@admin)

      patch user_group_path(@plain_group), params: { user_group: { name: 'Plain group', user_ids: [@admin.id], permissions: ['openwebui_chat', 'n8n_workflows'] } }

      assert_empty @plain_group.reload.permissions
      assert_empty @plain_group.users

      patch user_group_path(@plain_group), params: { user_group: { name: 'Plain group', user_ids: [@admin.id], permissions: ['openwebui_chat'] } }

      assert_equal ['openwebui_chat'], @plain_group.reload.permissions
      assert_equal [@admin], @plain_group.users
    end

    test 'an admin who holds the chat permission cannot add the workflow permission to the group it comes from' do
      chat_group = hold_chat_permission(@admin)
      sign_in(@admin)

      patch user_group_path(chat_group), params: { user_group: { name: chat_group.name, user_ids: [@admin.id], permissions: ['openwebui_chat', 'n8n_workflows'] } }

      assert_equal ['openwebui_chat'], chat_group.reload.permissions
    end

    test 'an admin who holds the chat permission puts a user into a group that grants it, but not into one that also grants the workflow permission' do
      chat_group = hold_chat_permission(@admin)
      user = build_throwaway_user(role_id: DataCycleCore::Role.find_by(name: 'standard').id)
      sign_in(@admin)

      patch user_path(user), params: { user: { user_group_ids: [chat_group.id, @cockpit_group.id] } }

      assert_empty user.reload.user_group_ids

      patch user_path(user), params: { user: { user_group_ids: [chat_group.id] } }

      assert_equal [chat_group.id], user.reload.user_group_ids
    end

    test 'a super admin gives a user group the chat permission only while holding it' do
      sign_in(@super_admin)

      patch user_group_path(@plain_group), params: { user_group: { name: 'Plain group', user_ids: [@admin.id], permissions: ['openwebui_chat'] } }

      assert_empty @plain_group.reload.permissions

      hold_chat_permission(@super_admin)
      patch user_group_path(@plain_group), params: { user_group: { name: 'Plain group', user_ids: [@admin.id], permissions: ['openwebui_chat'] } }

      assert_equal ['openwebui_chat'], @plain_group.reload.permissions
      assert_equal [@admin], @plain_group.users
    end

    test 'a system admin hands out the AI cockpit without holding it' do
      sign_in(@system_admin)

      assert_not @system_admin.has_user_group_permission?('openwebui_chat')

      patch user_group_path(@cockpit_group), params: { user_group: { name: 'AI cockpit', user_ids: [@admin.id], permissions: ['openwebui_chat', 'n8n_workflows'] } }
      post create_user_groups_path, params: { user_group: { name: 'Own cockpit', user_ids: [@admin.id], permissions: ['n8n_workflows'] } }

      assert_equal [@admin], @cockpit_group.reload.users
      assert_equal ['n8n_workflows'], DataCycleCore::UserGroup.find_by!(name: 'Own cockpit').permissions
    end

    test 'the user group form offers the AI cockpit permissions the editor may hand out' do
      sign_in(@admin)
      get edit_user_group_path(@plain_group)

      assert_select 'select[name="user_group[permissions][]"]', count: 0

      hold_chat_permission(@super_admin)
      sign_in(@super_admin)
      get edit_user_group_path(@plain_group)

      assert_select 'select[name="user_group[permissions][]"] option[value="openwebui_chat"]'
      assert_select 'select[name="user_group[permissions][]"] option[value="n8n_workflows"]', count: 0

      sign_in(@system_admin)
      get edit_user_group_path(@plain_group)

      assert_select 'select[name="user_group[permissions][]"] option[value="openwebui_chat"]'
      assert_select 'select[name="user_group[permissions][]"] option[value="n8n_workflows"]'
    end

    test 'the user group form keeps the permissions it does not offer' do
      @plain_group.update!(permissions: ['set_by_a_feature_switched_off'])
      sign_in(@system_admin)

      get edit_user_group_path(@plain_group)

      assert_select 'input[type=hidden][name="user_group[permissions][]"][value="set_by_a_feature_switched_off"]'
    end

    test 'the user form keeps a membership the admin may not change, and changes the others' do
      user = build_throwaway_user(role_id: DataCycleCore::Role.find_by(name: 'standard').id, user_group_ids: [@cockpit_group.id])
      sign_in(@admin)

      get edit_user_path(user)

      assert_select "select[name='user[user_group_ids][]'] option[value='#{@plain_group.id}']"
      assert_select "select[name='user[user_group_ids][]'] option[value='#{@cockpit_group.id}']", count: 0
      assert_select "input[type=hidden][name='user[user_group_ids][]'][value='#{@cockpit_group.id}']"

      patch user_path(user), params: { user: { user_group_ids: ['', @cockpit_group.id, @plain_group.id] } }

      assert_equal [@cockpit_group.id, @plain_group.id].sort, user.reload.user_group_ids.sort
    end

    private

    def hold_chat_permission(user)
      DataCycleCore::UserGroup.create!(name: "Chat #{SecureRandom.hex(4)}", permissions: ['openwebui_chat'], users: [user])
    end
  end
end
