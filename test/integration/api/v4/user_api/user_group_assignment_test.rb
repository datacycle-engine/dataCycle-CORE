# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Api
    module V4
      module UserApi
        class UserGroupAssignmentTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
          # user_groups is no default user param: a project lists it to let the User API set userGroupIds
          setup do
            @user_params = DataCycleCore.features[:user_api][:user_params]
            DataCycleCore.features[:user_api][:user_params] = @user_params.merge(user_groups: nil)
            DataCycleCore::Feature::UserApi.reload
          end

          teardown do
            DataCycleCore.features[:user_api][:user_params] = @user_params
            DataCycleCore::Feature::UserApi.reload
          end

          test 'PATCH /api/v4/users/update - refuses a user who puts themselves into a user group without set_user_groups' do
            user = build_api_user('guest')

            patch api_v4_users_update_path, headers: auth_headers(user), params: { userGroupIds: [administrators.id] }

            assert_response :unauthorized
            assert_empty user.reload.user_group_ids
          end

          test 'PATCH /api/v4/users/update - sets the user groups of a user with set_user_groups' do
            user = build_api_user('admin')

            patch api_v4_users_update_path, headers: auth_headers(user), params: { userGroupIds: [test_user_group.id] }

            assert_response :ok
            assert_equal [test_user_group.id], user.reload.user_group_ids
          end

          test 'PATCH /api/v4/users/:id - refuses a service token that changes the user groups without set_user_groups' do
            service_user = build_api_user('standard', user_group_ids: [DataCycleCore::UserGroup.find_or_create_by!(name: 'Service Tokens').id])
            guest = build_api_user('guest', user_group_ids: [test_user_group.id])

            patch api_v4_users_user_path(id: guest.id), headers: auth_headers(service_user), params: { userGroupIds: [administrators.id] }

            assert_response :unauthorized
            assert_equal [test_user_group.id], guest.reload.user_group_ids
          end

          # the sign-up's caller holds set_user_groups, but signs up on behalf of whoever filled in the form
          test 'POST /api/v4/users/create - lets a sign-up join only the user groups the registration offers' do
            email = "user_api_groups_#{SecureRandom.hex(6)}@datacycle.at"

            post api_v4_users_create_path, headers: auth_headers(build_api_user('admin')), params: {
              email:, password: 'Sup3rSecret!1', givenName: 'User', familyName: 'Groups', userGroupIds: [test_user_group.id, administrators.id]
            }

            assert_response :created
            assert_equal [test_user_group.id], DataCycleCore::User.find_by!(email:).user_group_ids
          end

          private

          def test_user_group
            DataCycleCore::UserGroup.find_by!(name: 'TestUserGroup')
          end

          def administrators
            DataCycleCore::UserGroup.find_by!(name: 'Administrators')
          end
        end
      end
    end
  end
end
