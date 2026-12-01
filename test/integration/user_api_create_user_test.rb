# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # A user group that grants user_api_create_user (roles/common.yml) lets its members create users through
  # the user API, whatever their role, without taking the new account over the way an admin does
  # (Api::V4::UsersController#create).
  class UserApiCreateUserTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    include ActionMailer::TestHelper

    PASSWORD = 'Chosen1Secret!'

    test 'POST /api/v4/users/create - a member of the user group creates a guest who sets a password through a mail, and gets no token' do
      member = build_api_user('external_user', user_group_ids: [create_users_group.id])
      email = "created_by_member_#{SecureRandom.hex(6)}@datacycle.at"

      mail = capture_emails { post api_v4_users_create_path, headers: auth_headers(member), params: { email:, givenName: 'Created', familyName: 'Member' } }.sole

      assert_response :created
      assert_equal email, response.parsed_body['email']
      assert_not response.parsed_body.key?('token')

      created = DataCycleCore::User.find_by!(email:)

      assert_equal member, created.creator
      assert created.is_role?('guest')
      assert_equal [email], mail.to
      assert_equal I18n.t('devise.mailer.set_password_instructions.subject', locale: created.ui_locale), mail.subject
      assert_includes (mail.html_part || mail).body.decoded, I18n.t('devise.mailer.set_password_instructions.user_api.instruction', locale: created.ui_locale)
      assert_predicate created, :confirmed?
    end

    test 'POST /api/v4/users/create - refuses a password from a member of the user group' do
      member = build_api_user('external_user', user_group_ids: [create_users_group.id])
      email = "password_by_member_#{SecureRandom.hex(6)}@datacycle.at"

      assert_no_emails { post api_v4_users_create_path, headers: auth_headers(member), params: { email:, password: PASSWORD, givenName: 'Created', familyName: 'Member' } }

      assert_response :unprocessable_content
      assert_equal({ 'password' => ['PASSWORD_NOT_ALLOWED'] }, response.parsed_body['errors'])
      assert_nil DataCycleCore::User.find_by(email:)
    end

    test 'POST /api/v4/users/create - a member of the user group gives the account no rank above their own' do
      with_allowed_ranks(0, 1) do
        guest = build_api_user('guest', user_group_ids: [create_users_group.id])
        external_user = build_api_user('external_user', user_group_ids: [create_users_group.id])

        post api_v4_users_create_path, headers: auth_headers(guest), params: { email: 'ranked_by_guest@datacycle.at', rank: 1, givenName: 'Ranked', familyName: 'Guest' }

        assert_response :unprocessable_content
        assert_nil DataCycleCore::User.find_by(email: 'ranked_by_guest@datacycle.at')

        post api_v4_users_create_path, headers: auth_headers(external_user), params: { email: 'ranked_by_external@datacycle.at', rank: 1, givenName: 'Ranked', familyName: 'External' }

        assert_response :created
        assert DataCycleCore::User.find_by!(email: 'ranked_by_external@datacycle.at').is_role?('external_user')
      end
    end

    test 'POST /api/v4/users/create - a member of the user group gives no rank that no role holds' do
      rank = DataCycleCore::Role.maximum(:rank) + 1

      with_allowed_ranks(0, rank) do
        member = build_api_user('guest', user_group_ids: [create_users_group.id])

        post api_v4_users_create_path, headers: auth_headers(member), params: { email: 'rank_without_role@datacycle.at', rank:, givenName: 'Ranked', familyName: 'Nowhere' }

        assert_response :unprocessable_content
        assert_nil DataCycleCore::User.find_by(email: 'rank_without_role@datacycle.at')
      end
    end

    test 'POST /api/v4/users/create - refuses a user outside the user group' do
      email = "created_by_outsider_#{SecureRandom.hex(6)}@datacycle.at"

      post api_v4_users_create_path, headers: auth_headers(build_api_user('external_user')), params: { email:, password: PASSWORD, givenName: 'Created', familyName: 'Outsider' }

      assert_response :unauthorized
      assert_nil DataCycleCore::User.find_by(email:)
    end

    test 'POST /api/v4/users/create - an admin sets the password and receives a token for the account' do
      email = "created_by_admin_#{SecureRandom.hex(6)}@datacycle.at"

      post api_v4_users_create_path, headers: auth_headers(build_api_user('admin')), params: { email:, password: PASSWORD, givenName: 'Created', familyName: 'Admin' }

      assert_response :created
      assert_predicate response.parsed_body['token'], :present?

      created = DataCycleCore::User.find_by!(email:)

      assert created.valid_password?(PASSWORD)
      assert_nil created.reset_password_token
    end

    test 'the user group grants creating users through the user API alone, not in the backend' do
      ability = DataCycleCore::Ability.new(build_api_user('external_user', user_group_ids: [create_users_group.id]))

      assert_equal ['user_api_create_user'], DataCycleCore::Feature::UserApi.user_group_permissions
      assert ability.can?(:create, :user_api_users)
      assert_not ability.can?(:create_user, DataCycleCore::User)
    end

    test 'the user group form offers the permission to a system admin, not to an admin without it' do
      plain_group = DataCycleCore::UserGroup.create!(name: 'Plain group')

      sign_in(DataCycleCore::User.find_by!(email: 'tester@datacycle.at'))
      get edit_user_group_path(plain_group)

      assert_select 'select[name="user_group[permissions][]"] option[value="user_api_create_user"]', count: 0

      sign_in(DataCycleCore::User.find_by!(email: 'system_admin@datacycle.at'))
      get edit_user_group_path(plain_group)

      assert_select 'select[name="user_group[permissions][]"] option[value="user_api_create_user"]'
    end

    private

    def create_users_group
      @create_users_group ||= DataCycleCore::UserGroup.create!(name: "Create users #{SecureRandom.hex(4)}", permissions: ['user_api_create_user'])
    end

    def with_allowed_ranks(*ranks)
      allowed_ranks = DataCycleCore.features[:user_api][:allowed_ranks]
      DataCycleCore.features[:user_api][:allowed_ranks] = ranks
      DataCycleCore::Feature::UserApi.reload

      yield
    ensure
      DataCycleCore.features[:user_api][:allowed_ranks] = allowed_ranks
      DataCycleCore::Feature::UserApi.reload
    end
  end
end
