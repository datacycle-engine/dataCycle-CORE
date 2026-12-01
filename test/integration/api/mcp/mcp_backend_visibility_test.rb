# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Api
    module Mcp
      # Both mounts show what the backend shows (Mcp::BackendScope): a forced backend user filter
      # narrows them as it narrows the dashboard, while a plain backend one, a default the user can
      # turn around there, and an api one do not -- core's valid_contents among the latter, so an
      # expired content counts. A watch list's mount applies the scope its page applies, watch_list.
      class McpBackendVisibilityTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
        include DataCycleCore::McpTestHelper

        before(:all) do
          DataCycleCore::Thing.delete_all

          @user = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
          @user.update!(access_token: SecureRandom.hex) if @user.access_token.blank?

          @alpha = create_content('Artikel', { name: 'MCP Backend Alpha' }, @user)
          @beta = create_content('Artikel', { name: 'MCP Backend Beta' }, @user)
          @endpoint = DataCycleCore::StoredFilter.create!(
            name: 'mcp backend visibility',
            user_id: @user.id,
            parameters: [{ 'c' => 'd', 't' => 'template_names', 'v' => ['Artikel'] }]
          )
          @watch_list = DataCycleCore::WatchList.create!(full_path: 'mcp backend visibility', user_id: @user.id)
          @watch_list.watch_list_data_hashes.create!(thing: @alpha)
          @watch_list.watch_list_data_hashes.create!(thing: @beta)
          @previous_user_filters = DataCycleCore.user_filters.deep_dup
        end

        teardown do
          DataCycleCore.user_filters = @previous_user_filters
        end

        test 'an expired content counts on both mounts, as it does on the dashboard' do
          DataCycleCore::Thing.where(id: @beta.id).update_all("validity_range = tstzrange(now() - interval '3 days', now() - interval '2 days')")

          assert_equal 2, call_tool('search_contents', {})['count']
          assert_equal 2, call_tool('search_contents', {}, endpoint_id: @endpoint.id)['count']
          assert_equal @beta.id, call_tool('get_content', { 'id' => @beta.id })['@id']
        end

        test 'a forced backend user filter narrows both mounts and the endpoint described from the global one' do
          with_user_filter(scope: 'backend', force: true)

          assert_equal [@alpha.id], call_tool('search_contents', {})['items'].pluck('id')
          assert_equal [@alpha.id], call_tool('search_contents', {}, endpoint_id: @endpoint.id)['items'].pluck('id')
          assert_equal 1, call_tool('describe_endpoint', { 'endpoint_id' => @endpoint.id })['content_count']
        end

        test 'a plain backend user filter does not narrow the mounts' do
          with_user_filter(scope: 'backend', force: false)

          assert_equal 2, call_tool('search_contents', {})['count']
          assert_equal 2, call_tool('search_contents', {}, endpoint_id: @endpoint.id)['count']
        end

        test 'a forced api user filter does not narrow the mounts' do
          with_user_filter(scope: 'api', force: true)

          assert_equal 2, call_tool('search_contents', {})['count']
          assert_equal 2, call_tool('search_contents', {}, endpoint_id: @endpoint.id)['count']
        end

        test 'a watch list is served with its contents under the forced watch_list user filters' do
          create_content('Artikel', { name: 'MCP Backend Outside The Watch List' }, @user)

          assert_equal 2, call_tool('search_contents', {}, endpoint_id: @watch_list.id)['count']

          with_user_filter(scope: 'watch_list', force: true)

          assert_equal [@alpha.id], call_tool('search_contents', {}, endpoint_id: @watch_list.id)['items'].pluck('id')
          assert_equal 1, call_tool('describe_endpoint', { 'endpoint_id' => @watch_list.id })['content_count']
        end

        # WatchListsController#show applies watch_list alone, so a backend entry narrows the dashboard
        # but not a watch list's page.
        test 'a forced backend user filter does not narrow a watch list' do
          with_user_filter(scope: 'backend', force: true)

          assert_equal 2, call_tool('search_contents', {}, endpoint_id: @watch_list.id)['count']
        end

        private

        def with_user_filter(scope:, force:)
          DataCycleCore.user_filters = @previous_user_filters.merge(
            'tmp_mcp_visibility' => {
              'segments' => [{ 'name' => 'DataCycleCore::Abilities::Segments::UsersByRole', 'parameters' => [@user.role_name] }],
              'force' => force,
              'scope' => [scope],
              'stored_filter' => [{ 'content_ids' => [@alpha.id] }]
            }
          )
        end
      end
    end
  end
end
