# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # test/dummy switches the feature on, so an instance without Open WebUI and n8n is played by
  # stubbing it off.
  class AiCockpitTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include DataCycleCore::AiCockpitTestHelper

    SUBJECTS = [:openwebui_chat, :n8n_workflows].freeze

    # Read from the file the gem ships, the way McpTest does: the merged DataCycleCore.features
    # carries test/dummy's switch instead.
    def shipped_enabled(compose_profiles)
      previous = ENV.fetch('COMPOSE_PROFILES', nil)
      ENV['COMPOSE_PROFILES'] = compose_profiles
      features = DataCycleCore::Engine.root.join('config', 'configurations', 'features.yml')

      YAML.safe_load(ERB.new(features.read).result, permitted_classes: [Symbol], aliases: true).fetch(:ai_cockpit).fetch(:enabled)
    ensure
      ENV['COMPOSE_PROFILES'] = previous
    end

    # system_admin takes an OAuth login (User#system_admin_requires_oauth), and keycloak's is not the one
    # that makes a system admin work in n8n as its owner
    def user_with_role(role, **overrides)
      attributes = { role_id: DataCycleCore::Role.find_by(name: role).id, email: "ai_cockpit_#{SecureRandom.hex(6)}@datacycle.at" }
      attributes[:providers] = { 'keycloak' => SecureRandom.hex(6) } if role == 'system_admin'
      build_throwaway_user(**attributes, **overrides)
    end

    def ability_of(role, **)
      DataCycleCore::Ability.new(user_with_role(role, **))
    end

    test 'the gem switches it on where the compose profiles name ai_cockpit' do
      assert shipped_enabled('n8n, ai_cockpit')
      assert_not shipped_enabled('ai_cockpit_old,openwebui')
      assert_not shipped_enabled(nil)
    end

    test 'the chat and workflow permissions hold only while it is enabled' do
      user = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
      grant_ai_cockpit(user)
      ability = DataCycleCore::Ability.new(user)

      assert(SUBJECTS.all? { |subject| ability.can?(:show, subject) })

      DataCycleCore::Feature::AiCockpit.stub(:enabled?, false) do
        assert(SUBJECTS.none? { |subject| ability.can?(:show, subject) })
      end
    end

    test 'the members of a user group that grants them hold the chat and workflow permissions, whatever their role' do
      roles = ['guest', 'standard', 'admin', 'super_admin', 'system_admin']
      members = roles.map { |role| user_with_role(role) }
      DataCycleCore::UserGroup.create!(name: 'AI cockpit', permissions: SUBJECTS.map(&:to_s), users: members)

      members.each do |member|
        assert(SUBJECTS.all? { |subject| DataCycleCore::Ability.new(member.reload).can?(:show, subject) }, "member, #{member.role.name}")
      end
      roles.each do |role|
        assert(SUBJECTS.none? { |subject| ability_of(role).can?(:show, subject) }, "no member, #{role}")
      end
    end

    test 'a system admin with a pixelpoint_aad_v2 login reaches n8n through the user group, and works in it as its owner' do
      system_admin = user_with_role('system_admin', providers: { 'pixelpoint_aad_v2' => 'test-system-admin' })

      assert_not DataCycleCore::Ability.new(system_admin).can?(:show, :n8n_workflows)

      DataCycleCore::UserGroup.create!(name: 'n8n', permissions: ['n8n_workflows'], users: [system_admin])
      ability = DataCycleCore::Ability.new(system_admin.reload)

      assert ability.can?(:show, :n8n_workflows)
      assert DataCycleCore::Feature::AiCockpit.works_as_n8n_owner?(ability)
      assert_not ability.can?(:show, :openwebui_chat)
    end

    test 'an admin or super admin changes a user group that grants the AI cockpit only with permissions of their own' do
      chat_group = DataCycleCore::UserGroup.create!(name: 'Chat', permissions: ['openwebui_chat'])
      cockpit_group = DataCycleCore::UserGroup.create!(name: 'AI cockpit', permissions: SUBJECTS.map(&:to_s))
      plain_group = DataCycleCore::UserGroup.create!(name: 'Plain group')
      plain_group.update_column(:permissions, nil)
      groups = [chat_group, cockpit_group, plain_group]

      ['admin', 'super_admin'].each do |role|
        editor = user_with_role(role)
        ability = DataCycleCore::Ability.new(editor)

        assert ability.can?(:read, cockpit_group), "read, #{role}"
        assert ability.can?(:update, plain_group), "update a plain group, #{role}"
        assert ability.can?(:create, DataCycleCore::UserGroup.new), "create a plain group, #{role}"
        assert_not ability.can?(:update, chat_group), "update, #{role} without the chat permission"
        assert_not ability.can?(:destroy, chat_group), "destroy, #{role} without the chat permission"
        assert_not ability.can?(:create, DataCycleCore::UserGroup.new(permissions: ['openwebui_chat'])), "create, #{role} without the chat permission"
        assert_equal [plain_group], DataCycleCore::UserGroup.accessible_by(ability, :update).where(id: groups).to_a, "accessible, #{role} without the chat permission"

        chat_group.users << editor
        ability = DataCycleCore::Ability.new(editor.reload)

        assert ability.can?(:update, chat_group), "update, #{role} with the chat permission"
        assert ability.can?(:destroy, chat_group), "destroy, #{role} with the chat permission"
        assert_not ability.can?(:update, cockpit_group), "update, #{role} with the chat permission alone"
        assert_equal [chat_group, plain_group].sort_by(&:id), DataCycleCore::UserGroup.accessible_by(ability, :update).where(id: groups).sort_by(&:id), "accessible, #{role} with the chat permission"

        grant_ai_cockpit(editor)
        ability = DataCycleCore::Ability.new(editor.reload)

        assert ability.can?(:update, cockpit_group), "update, #{role} with both permissions"
        assert_equal groups.sort_by(&:id), DataCycleCore::UserGroup.accessible_by(ability, :update).where(id: groups).sort_by(&:id), "accessible, #{role} with both permissions"
      end
    end

    test 'a system admin changes a user group that grants the AI cockpit without holding its permissions' do
      cockpit_group = DataCycleCore::UserGroup.create!(name: 'AI cockpit', permissions: SUBJECTS.map(&:to_s))
      system_admin = ability_of('system_admin')

      assert system_admin.can?(:update, cockpit_group)
      assert system_admin.can?(:destroy, cockpit_group)
      assert system_admin.can?(:create, DataCycleCore::UserGroup.new(permissions: SUBJECTS.map(&:to_s)))
      assert_includes DataCycleCore::UserGroup.accessible_by(system_admin, :update), cockpit_group
    end

    test 'every permission a user group grants through the feature is one an admin or super admin hands out only while holding it' do
      assert_equal SUBJECTS.map(&:to_s).sort, DataCycleCore::Feature::AiCockpit.user_group_permissions.sort

      ['admin', 'super_admin'].product(DataCycleCore::Feature::AiCockpit.user_group_permissions).each do |role, permission|
        editor = user_with_role(role)
        user_group = DataCycleCore::UserGroup.new(permissions: [permission])

        assert_not DataCycleCore::Ability.new(editor).can?(:update, user_group), "#{role} without #{permission}"

        DataCycleCore::UserGroup.create!(name: "#{permission} #{SecureRandom.hex(4)}", permissions: [permission], users: [editor])

        assert DataCycleCore::Ability.new(editor.reload).can?(:update, user_group), "#{role} with #{permission}"
      end
    end

    # SubjectByEnabledFeature is also what hides a permission from the permissions list while its
    # feature is disabled, so a role file granting one of them through another segment would show
    # an instance without the AI cockpit a permission for it.
    test 'every role grants the chat and workflow permissions through the feature' do
      definitions = DataCycleCore::Abilities::PermissionsList.list.pluck(:definition).select do |definition|
        Array.wrap(definition.try(:subject)).intersect?(SUBJECTS)
      end

      assert_not_empty definitions
      definitions.each do |definition|
        assert_instance_of DataCycleCore::Abilities::Segments::SubjectByEnabledFeature, definition
        assert_equal DataCycleCore::Feature::AiCockpit, definition.feature
      end
    end
  end
end
