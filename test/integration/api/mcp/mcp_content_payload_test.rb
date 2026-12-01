# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Api
    module Mcp
      # get_content renders through the APIv4 (Mcp::ContentPayload): the node the REST API returns
      # under the same endpoint, with line and area geometries summarized, and with the linked
      # contents the backend shows rather than those the REST API's linked filter lets through.
      class McpContentPayloadTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
        include DataCycleCore::McpTestHelper

        before(:all) do
          DataCycleCore::Thing.delete_all

          @user = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
          @user.update!(access_token: SecureRandom.hex) if @user.access_token.blank?
          @tour = DataCycleCore::DummyDataHelper.create_data('tour')
          @previous_user_filters = DataCycleCore.user_filters.deep_dup
        end

        teardown do
          DataCycleCore.user_filters = @previous_user_filters
        end

        test 'get_content returns the node GET /api/v4/things/:id returns' do
          result = call_tool('get_content', { 'id' => @tour.id })
          expected = rest_node(api_v4_thing_path(id: @tour.id))

          assert_equal expected.except('geo'), result.except('geo', 'backend_url')
        end

        # The request comes in on http://localhost, the test env's emails link to localhost:3000.
        test 'get_content links the backend page on the host the emails link to, not the request host' do
          assert_equal "http://localhost:3000/things/#{@tour.id}", call_tool('get_content', { 'id' => @tour.id })['backend_url']
        end

        test 'get_content on an endpoint returns the node the endpoint returns, with its concept trees only' do
          june = DataCycleCore::Concept.id_for_tree_with_name('Monate', 'Juni')
          endpoint = DataCycleCore::StoredFilter.create!(
            name: 'mcp content payload test',
            user_id: @user.id,
            api: true,
            concept_scheme_ids: [DataCycleCore::ConceptScheme.find_by(name: 'Tags').id],
            parameters: [{ 'c' => 'd', 't' => 'template_names', 'v' => ['Tour'] }]
          )

          result = call_tool('get_content', { 'id' => @tour.id }, endpoint_id: endpoint.id)
          expected = rest_node(api_v4_stored_filter_path(id: endpoint.id, content_id: @tour.id))

          assert_equal expected.except('geo'), result.except('geo', 'backend_url')
          assert_includes call_tool('get_content', { 'id' => @tour.id })['dc:classification'].pluck('@id'), june
          assert_not_includes Array.wrap(result['dc:classification']).pluck('@id'), june
        end

        test 'get_content summarizes the line and names where its coordinates are' do
          envelope = call_tool_raw('get_content', { 'id' => @tour.id }).dig('result', 'structuredContent')
          line = envelope.dig('data', 'geo', 'line')
          points = @tour.line.geometry_n(0).points

          assert_equal 'MultiLineString', line['type']
          assert_equal points.size, line['point_count']
          assert_equal [points.map(&:x).min, points.map(&:y).min, points.map(&:x).max, points.map(&:y).max], line['bounding_box']
          assert_equal [points.first.x, points.first.y], line['start']
          assert_equal [points.last.x, points.last.y], line['end']
          assert_includes envelope['warnings'].join, 'geo.line'
        end

        test 'get_content keeps a text that only looks like a geometry' do
          article = create_content('Artikel', { name: 'POLYGON (Live)' }, @user)

          assert_equal 'POLYGON (Live)', call_tool('get_content', { 'id' => article.id })['name']
        end

        # Rendered in the mount's language, the article would come back as @id and @type alone.
        test 'get_content renders a content without the mount language in its first translation' do
          article = I18n.with_locale(:en) { create_content('Artikel', { name: 'MCP English Only' }, @user) }

          assert_equal 'MCP English Only', call_tool('get_content', { 'id' => article.id })['name']
        end

        test 'get_content keeps the linked contents the api_linked user filter hides from the REST API' do
          DataCycleCore.user_filters = DataCycleCore::ApiV4Helper.poi_only_linked_user_filter

          assert_nil rest_node(api_v4_thing_path(id: @tour.id))['image']
          assert_predicate call_tool('get_content', { 'id' => @tour.id })['image'], :present?
        end

        # The case behind the ceiling: an imported description of 3 MB, almost all of it empty
        # paragraphs, in a content that renders fine through the REST API.
        test 'a content above the response ceiling comes back as an error that names backend_url as the way out' do
          article = create_content('Artikel', { name: 'MCP Oversized', description: 'x' * DataCycleCore::Mcp::Tools::Publication::MAX_RESPONSE_BYTES }, @user)

          result = call_tool_raw('get_content', { 'id' => article.id })['result']

          assert result['isError']
          assert_equal I18n.t('exceptions.data_cycle_core/error/api/bad_request_error.response_too_large', locale: I18n.default_locale), result.dig('structuredContent', 'errors', 0, 'title')
          assert_includes result.dig('structuredContent', 'errors', 0, 'detail'), DataCycleCore::Mcp::Translations.t('tools.get_content.response_too_large')
        end

        # get_content has nothing to narrow, a list tool has its limit and filters.
        test 'a list tool above the response ceiling is told to narrow the call' do
          error = assert_raises(DataCycleCore::Error::Api::BadRequestError) do
            DataCycleCore::Mcp::Tools::SearchContents.reject_oversized!('x' * (DataCycleCore::Mcp::Tools::Publication::MAX_RESPONSE_BYTES + 1), locale: I18n.default_locale)
          end

          assert_includes error.data[:detail], DataCycleCore::Mcp::Translations.t('errors.response_too_large_advice')
        end

        private

        def rest_node(path)
          get path, headers: { Authorization: "Bearer #{@user.access_token}" }

          assert_response :success
          response.parsed_body['@graph'].first
        end
      end
    end
  end
end
