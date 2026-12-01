# frozen_string_literal: true

require 'test_helper'
require 'json'

module DataCycleCore
  module Api
    module V4
      class WatchListTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
        before(:all) do
          @user = User.find_by(email: 'tester@datacycle.at')
          DataCycleCore::Thing.delete_all
          @routes = Engine.routes
          @content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'TestArtikel' }, user: @user)
          @content2 = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'TestArtikel2' }, user: @user)
          @watch_list = DataCycleCore::TestPreparations.create_watch_list(name: 'TestWatchList')
          DataCycleCore::WatchListDataHash.find_or_create_by(watch_list_id: @watch_list.id, thing_id: @content.id)
        end

        setup do
          sign_in(@user)
          @previous_user_filters = DataCycleCore.user_filters.deep_dup
        end

        teardown do
          DataCycleCore.user_filters = @previous_user_filters
        end

        test '/api/v4/endpoints/:uuid with a valid watch_list' do
          get api_v4_stored_filter_path(id: @watch_list.id)

          assert_equal('application/json; charset=utf-8', response.content_type)
          json_data = response.parsed_body

          assert_equal(1, json_data['@graph'].size)
          assert_equal(1, json_data['meta']['total'].to_i)
          assert_equal(@watch_list.id, json_data.dig('meta', 'collection', 'id'))
          assert_equal(@watch_list.name, json_data.dig('meta', 'collection', 'name'))
        end

        test '/api/v4/endpoints/:uuid with a valid watch_list slug' do
          get api_v4_stored_filter_path(id: @watch_list.slug)

          assert_equal('application/json; charset=utf-8', response.content_type)
          json_data = response.parsed_body

          assert_equal(1, json_data['@graph'].size)
          assert_equal(1, json_data['meta']['total'].to_i)
          assert_equal(@watch_list.id, json_data.dig('meta', 'collection', 'id'))
          assert_equal(@watch_list.name, json_data.dig('meta', 'collection', 'name'))
        end

        # #53697: past join_collapse_limit, Postgres joins in the written order, so the watch list and
        # the request's filter narrow the endpoint before the user filters do (StoredFilterExtensions::Things#apply)
        test '/api/v4/endpoints/:uuid writes the forced api user filters after the watch list and the request filter' do
          watch_list = DataCycleCore::TestPreparations.create_watch_list(name: 'TestWatchList user filters last')
          [@content, @content2].each { |content| watch_list.watch_list_data_hashes.create!(thing: content) }
          excluded = DataCycleCore::StoredFilter.create!(name: 'excluded by a user filter', user_id: @user.id, parameters: [{ 't' => 'content_ids', 'v' => [@content2.id] }])
          DataCycleCore.user_filters = {
            tmp_api_scope: {
              'segments' => [{ 'name' => 'DataCycleCore::Abilities::Segments::UsersByRole', 'parameters' => [@user.role_name] }],
              'force' => true,
              'scope' => ['api'],
              'stored_filter' => [{ 'not_union_filter_ids' => [excluded.id] }]
            }
          }

          statements = []
          collect = ->(*, payload) { statements << payload[:sql] if payload[:sql].include?('excluded_ids') }
          ActiveSupport::Notifications.subscribed(collect, 'sql.active_record') do
            get api_v4_stored_filter_path(id: watch_list.id, filter: { contentId: { in: [[@content.id, @content2.id].join(',')] } })
          end
          sql = statements.first
          user_filter_at = sql.index('NOT (EXISTS')

          assert_equal([@content.id], response.parsed_body['@graph'].pluck('@id'))
          assert_operator sql.index('EXISTS (SELECT 1 FROM "watch_list_data_hashes"'), :<, user_filter_at
          assert_operator sql.index('"things"."id" IN ('), :<, user_filter_at
        end
      end
    end
  end
end
