# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Api
    module V4
      module UserApi
        class SearchTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
          setup do
            @admin = build_api_user('admin')
            @guest = build_api_user('guest')
          end

          test 'POST /api/v4/users/search - finds the user holding the address, whatever its case and surrounding spaces' do
            post api_v4_users_search_path, headers: auth_headers(@admin), params: { email: " #{@guest.email.upcase} " }

            assert_response :ok
            assert_equal([@guest.id], response.parsed_body.pluck('id'))
          end

          # /users/search sits above /users/:id, which would otherwise take the request for a user id
          test 'GET /api/v4/users/search - finds the user holding the address' do
            get api_v4_users_search_path, headers: auth_headers(@admin), params: { email: @guest.email }

            assert_response :ok
            assert_equal([@guest.id], response.parsed_body.pluck('id'))
          end

          test 'POST /api/v4/users/search - answers an empty list for an unknown address' do
            post api_v4_users_search_path, headers: auth_headers(@admin), params: { email: 'unknown@datacycle.at' }

            assert_response :ok
            assert_equal([], response.parsed_body)
          end

          test 'POST /api/v4/users/search - answers an empty list for a user the caller may not show' do
            super_admin = build_api_user('super_admin')

            post api_v4_users_search_path, headers: auth_headers(@admin), params: { email: super_admin.email }

            assert_response :ok
            assert_equal([], response.parsed_body)
          end

          test 'POST /api/v4/users/search - a guest finds only their own account' do
            post api_v4_users_search_path, headers: auth_headers(@guest), params: { email: @admin.email }

            assert_equal([], response.parsed_body)

            post api_v4_users_search_path, headers: auth_headers(@guest), params: { email: @guest.email }

            assert_equal([@guest.id], response.parsed_body.pluck('id'))
          end

          test 'POST /api/v4/users/search - answers bad request without an address' do
            post api_v4_users_search_path, headers: auth_headers(@admin), params: { email: ' ' }

            assert_response :bad_request
            assert_equal('email is required', response.parsed_body.dig('errors', 0, 'detail'))
          end
        end
      end
    end
  end
end
