# frozen_string_literal: true

require 'test_helper'
require 'json'

module DataCycleCore
  module Api
    module V4
      # Coverage for the cheap, non-render-heavy branches of Api::V4::ContentsController
      # (the index/show happy paths are covered by test/integration/api/v4/content/*).
      class ContentsControllerCoverageTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
        include DataCycleCore::ApiV4Helper

        before(:all) do
          DataCycleCore::Thing.delete_all
          @routes = Engine.routes
          @user = User.find_by(email: 'tester@datacycle.at')
          DataCycleCore::DummyDataHelper.create_data('poi')
          @endpoint = DataCycleCore::StoredFilter.create!(name: 'api endpoint', user: @user, language: ['de'], api: true)
          @external_source_id = DataCycleCore::ExternalSystem.first.id
          @poi = DataCycleCore::Thing.where.not(content_type: 'embedded').first
        end

        setup do
          sign_in(@user)
        end

        test 'index in geojson format 404s when the geojson serializer is disabled' do
          post api_v4_things_path(format: :geojson)

          assert_response :not_found
        end

        test 'select without ids responds bad_request' do
          get api_v4_contents_select_path

          assert_response :bad_request
          assert_equal 'No ids given!', response.parsed_body['error']
        end

        test 'select_by_external_keys without keys responds bad_request' do
          get api_v4_things_select_by_external_key_path(external_source_id: @external_source_id)

          assert_response :bad_request
          assert_equal 'No ids given!', response.parsed_body['error']
        end

        test 'typeahead returns a suggest graph' do
          get api_v4_typeahead_path(id: @endpoint.id, search: 'a')

          assert_response :success
          assert_equal 'dcls:Statistics', response.parsed_body.dig('@graph', '@type')
          assert response.parsed_body.dig('@graph', 'suggest').is_a?(::Array)
        end

        test 'typeahead_by_title returns a suggest graph' do
          get api_v4_typeahead_by_title_path(id: @endpoint.id, search: 'a')

          assert_response :success
          assert_equal 'dcls:Statistics', response.parsed_body.dig('@graph', '@type')
        end

        test 'timeseries json responds bad_request for a content without that series' do
          get api_v4_thing_timeseries_path(id: @poi.id, timeseries: 'no_such_series', format: 'json')

          assert_response :bad_request
          assert_predicate response.parsed_body['error'], :present?
        end

        test 'timeseries csv responds bad_request for a content without that series' do
          get api_v4_thing_timeseries_path(id: @poi.id, timeseries: 'no_such_series', format: 'csv')

          assert_response :bad_request
          assert_includes response.body, 'error'
        end

        test 'statistics json renders for an allowed attribute' do
          get api_v4_statistics_path(id: @endpoint.id, attribute: 'dct:created', format: 'json')

          assert_response :success
        end

        test 'statistics json responds bad_request for an unknown attribute' do
          get api_v4_statistics_path(id: @endpoint.id, attribute: 'dct:bogus', format: 'json')

          assert_response :bad_request
          assert_predicate response.parsed_body['error'], :present?
        end

        test 'statistics json counts events per occurrence day for a schedule attribute' do
          day = Date.new(Date.current.year + 1, 3, 1)
          schedule = { 'start_time' => { 'time' => day.in_time_zone.change(hour: 10), 'zone' => 'Europe/Vienna' }, 'duration' => 1.hour.to_i }
          DataCycleCore::TestPreparations.create_content(template_name: 'Event', data_hash: { name: 'Event', event_schedule: [schedule] }, prevent_history: true)

          get api_v4_statistics_path(id: @endpoint.id, attribute: 'eventSchedule', format: 'json'), params: { groupBy: 'day', dataFormat: 'object', time: { in: { min: day.iso8601, max: day.end_of_month.iso8601 } } }

          assert_response :success
          assert_equal [{ 'x' => day.iso8601, 'y' => 1 }], response.parsed_body['data']
        end

        test 'statistics json reads groupBy, time and filter from a POST body' do
          day = Date.new(Date.current.year + 1, 3, 1)
          schedule = { 'start_time' => { 'time' => day.in_time_zone.change(hour: 10), 'zone' => 'Europe/Vienna' }, 'duration' => 1.hour.to_i }
          event = DataCycleCore::TestPreparations.create_content(template_name: 'Event', data_hash: { name: 'Event', event_schedule: [schedule] }, prevent_history: true)
          DataCycleCore::TestPreparations.create_content(template_name: 'Event', data_hash: { name: 'Other event', event_schedule: [schedule] }, prevent_history: true)

          post api_v4_statistics_path(id: @endpoint.id, attribute: 'eventSchedule', format: 'json'), params: { groupBy: 'day', dataFormat: 'object', time: { in: { min: day.iso8601, max: day.end_of_month.iso8601 } }, filter: { contentId: { in: [event.id] } } }, as: :json

          assert_response :success
          assert_equal [{ 'x' => day.iso8601, 'y' => 1 }], response.parsed_body['data']
        end

        test 'statistics json responds bad_request for a numeric groupBy in a POST body' do
          post api_v4_statistics_path(id: @endpoint.id, attribute: 'dct:created', format: 'json'), params: { groupBy: 1 }, as: :json

          assert_response :bad_request
          assert_equal [{ 'source' => { 'parameter' => 'groupBy' }, 'title' => 'Invalid Query Parameter', 'detail' => 'must be a string' }], response.parsed_body['errors']
        end

        test 'statistics json responds bad_request for a numeric time bound in a POST body' do
          post api_v4_statistics_path(id: @endpoint.id, attribute: 'dct:created', format: 'json'), params: { time: { in: { min: 2026 } } }, as: :json

          assert_response :bad_request
          assert_equal [{ 'source' => { 'parameter' => 'time[in][min]' }, 'title' => 'Invalid Query Parameter', 'detail' => 'must be a string' }], response.parsed_body['errors']
        end

        test 'statistics json responds bad_request for a schedule attribute without time range' do
          get api_v4_statistics_path(id: @endpoint.id, attribute: 'eventSchedule', format: 'json'), params: { groupBy: 'day' }

          assert_response :bad_request
          assert_predicate response.parsed_body['error'], :present?
        end

        test 'statistics csv renders for an allowed attribute' do
          get api_v4_statistics_path(id: @endpoint.id, attribute: 'dct:created', format: 'csv')

          assert_response :success
          assert_equal 'text/csv', response.media_type
        end

        test 'statistics csv responds bad_request for an unknown attribute' do
          get api_v4_statistics_path(id: @endpoint.id, attribute: 'dct:bogus', format: 'csv')

          assert_response :bad_request
        end

        test 'elevation_profile 404s for content without line geometry' do
          get api_v4_content_elevation_profile_path(id: @endpoint.id, content_id: @poi.id)

          assert_response :not_found
          assert_predicate response.parsed_body['error'], :present?
        end
      end
    end
  end
end
