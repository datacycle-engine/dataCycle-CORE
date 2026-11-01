# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Api
    module V4
      module Mcp
        # The download tool hands out a URL instead of the file, so its check has to be the one the
        # REST download applies: a URL the REST download then refuses is a dead link the model reports
        # as an answer. In the dummy only gpx is enabled for downloads, and POI serializes to gpx
        # while Artikel serializes only to the disabled xml, json and indesign.
        class McpDownloadTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
          include DataCycleCore::McpTestHelper

          before(:all) do
            @creator = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
            @creator.update!(access_token: SecureRandom.hex) if @creator.access_token.blank?

            @poi = DataCycleCore::TestPreparations.create_content(template_name: 'POI', data_hash: DataCycleCore::TestPreparations.load_dummy_data_hash('places', 'place3'))
            @article = create_content('Artikel', { name: 'MCP Download Article' }, @creator)
            @endpoint = DataCycleCore::StoredFilter.create!(
              name: 'mcp download test',
              user_id: @creator.id,
              api: true,
              parameters: [{ 'c' => 'd', 't' => 'template_names', 'v' => ['POI', 'Artikel'] }]
            )
          end

          test 'download returns a URL the REST download serves' do
            result = call_tool('download', { 'id' => @poi.id, 'format' => 'gpx' })

            get URI(result['url']).request_uri, headers: { Authorization: "Bearer #{@creator.access_token}" }

            assert_response :success
            assert_includes response.body, @poi.name
          end

          # Without a language the REST download scopes to the default locale, while the MCP mount
          # queries every language: the URL of this POI answered 404.
          test 'download returns a URL the REST download serves for a content without a German translation' do
            english = I18n.with_locale(:en) { create_content('POI', { name: 'MCP Download English POI', location: 'POINT (14.99 47.54)' }, @creator) }
            result = call_tool('download', { 'id' => english.id, 'format' => 'gpx' })

            get URI(result['url']).request_uri, headers: { Authorization: "Bearer #{@creator.access_token}" }

            assert_response :success
            assert_includes response.body, english.id
          end

          test 'the endpoint download covers contents in every language' do
            serialize_config = DataCycleCore.features[:serialize].deep_dup
            download_config = DataCycleCore.features[:download].deep_dup
            name = 'MCP Download English Article'
            I18n.with_locale(:en) { create_content('Artikel', { name: }, @creator) }
            DataCycleCore.features[:serialize][:serializers][:json] = true
            DataCycleCore.features[:download][:downloader][:content][:stored_filter][:enabled] = true
            DataCycleCore.features[:download][:downloader][:content][:stored_filter][:serializers][:json] = true
            DataCycleCore::Feature::Serialize.reload
            DataCycleCore::Feature::Download.reload

            result = call_tool('download', { 'format' => 'json' })
            get URI(result['url']).request_uri, headers: { Authorization: "Bearer #{@creator.access_token}" }

            assert_response :success
            assert_includes response.parsed_body['data'].pluck('headline'), name
          ensure
            DataCycleCore.features[:serialize][:serializers] = serialize_config[:serializers]
            DataCycleCore.features[:download][:downloader] = download_config[:downloader]
            DataCycleCore::Feature::Serialize.reload
            DataCycleCore::Feature::Download.reload
          end

          test 'download refuses a content whose template enables no download format' do
            body = call_tool_raw('download', { 'id' => @article.id, 'format' => 'gpx' })

            assert body.dig('result', 'isError')
            assert_equal DataCycleCore::Mcp::Translations.t('errors.download_not_allowed'), body.dig('result', 'structuredContent', 'errors', 0, 'detail')
          end

          test 'download names the enabled formats when the requested one is not' do
            body = call_tool_raw('download', { 'id' => @poi.id, 'format' => 'json' })

            assert body.dig('result', 'isError')
            assert_equal DataCycleCore::Mcp::Translations.t('errors.download_format_not_allowed', requested: 'json', enabled: 'gpx'), body.dig('result', 'structuredContent', 'errors', 0, 'detail')
          end

          private

          def mcp_token
            @creator.access_token
          end

          def mcp_endpoint_id
            @endpoint.id
          end
        end
      end
    end
  end
end
