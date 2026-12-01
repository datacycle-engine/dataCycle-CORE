# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Api
    module V4
      module Mcp
        # Proves that every MCP tool sits behind the single gate of Api::V4::McpController#create,
        # the backend's rather than the REST API's: no token, an invalid token, and a valid token of
        # a user who may not open the saved search in the backend are rejected -- the last although
        # the saved search is released for the API, which the REST routes would let through. A saved
        # search without an API release is served, since the backend opens it as well.
        class McpAuthorizationTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
          include DataCycleCore::McpTestHelper

          TOOL_ARGUMENTS = SCOPED_TOOL_ARGUMENTS

          before(:all) do
            @creator = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
            @creator.update!(access_token: SecureRandom.hex) if @creator.access_token.blank?
            @endpoint = DataCycleCore::StoredFilter.create!(
              name: 'mcp auth test',
              user_id: @creator.id,
              api: true,
              parameters: [{ 'c' => 'd', 't' => 'template_names', 'v' => ['Event'] }]
            )
          end

          test 'tools/list without any token is rejected like the REST routes' do
            jsonrpc_post('tools/list', {}, endpoint_id: @endpoint.id)

            assert_response :unauthorized
          end

          test 'tools/list with an invalid token is rejected like the REST routes' do
            jsonrpc_post('tools/list', {}, token: 'not-a-real-token', endpoint_id: @endpoint.id)

            assert_response :unauthorized
          end

          test 'tools/list of a user who may not open the saved search is rejected' do
            without_show_permission do
              jsonrpc_post('tools/list', {}, token: @creator.access_token, endpoint_id: @endpoint.id)
            end

            assert_response :unauthorized
          end

          test 'tools/list of a watch list succeeds, and is rejected for a user who may not open it' do
            watch_list = DataCycleCore::WatchList.create!(full_path: 'mcp auth test', user_id: @creator.id)

            jsonrpc_post('tools/list', {}, token: @creator.access_token, endpoint_id: watch_list.id)

            assert_response :success

            without_show_permission(DataCycleCore::WatchList) do
              jsonrpc_post('tools/list', {}, token: @creator.access_token, endpoint_id: watch_list.id)
            end

            assert_response :unauthorized
          end

          test 'tools/list of a saved search without an API release succeeds' do
            unreleased = DataCycleCore::StoredFilter.create!(name: 'mcp auth test unreleased', user_id: @creator.id, api: false, parameters: @endpoint.parameters)

            jsonrpc_post('tools/list', {}, token: @creator.access_token, endpoint_id: unreleased.id)

            assert_response :success
            assert_equal DataCycleCore::Mcp::Servers::SingleEndpointServer::TOOLS.size, response.parsed_body.dig('result', 'tools')&.size
          end

          # Guard against the map above going stale: a tool added to the server but not here would
          # simply not be checked, and the missing access-boundary test would look like a passing suite.
          test 'every endpoint tool is covered by the access-boundary checks' do
            assert_equal DataCycleCore::Mcp::Servers::SingleEndpointServer::TOOLS.map(&:tool_name).sort, TOOL_ARGUMENTS.keys.sort
          end

          TOOL_ARGUMENTS.each do |tool_name, arguments|
            test "tools/call #{tool_name} with an invalid token is rejected like the REST routes" do
              jsonrpc_post('tools/call', { 'name' => tool_name, 'arguments' => arguments }, token: 'not-a-real-token', endpoint_id: @endpoint.id)

              assert_response :unauthorized
            end

            test "tools/call #{tool_name} of a user who may not open the saved search is rejected" do
              without_show_permission do
                jsonrpc_post('tools/call', { 'name' => tool_name, 'arguments' => arguments }, token: @creator.access_token, endpoint_id: @endpoint.id)
              end

              assert_response :unauthorized
            end

            test "tools/call #{tool_name} with a valid token passes the access gate" do
              jsonrpc_post('tools/call', { 'name' => tool_name, 'arguments' => arguments }, token: @creator.access_token, endpoint_id: @endpoint.id)

              assert_response :success
            end
          end

          private

          def without_show_permission(subject = DataCycleCore::StoredFilter, &)
            without_permission(@creator, :show, subject, &)
          end
        end
      end
    end
  end
end
