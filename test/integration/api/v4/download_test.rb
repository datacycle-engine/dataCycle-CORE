# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Api
    module V4
      class DownloadTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
        before(:all) do
          @routes = Engine.routes
          @current_user = User.find_by(email: 'tester@datacycle.at')
          @place = DataCycleCore::TestPreparations.create_content(template_name: 'POI', data_hash: DataCycleCore::TestPreparations.load_dummy_data_hash('places', 'place3'))
          @endpoint = DataCycleCore::TestPreparations.create_watch_list(name: 'GPX Download Endpoint')
          @place.watch_lists << @endpoint
        end

        setup do
          sign_in(@current_user)
        end

        test 'download single thing as gpx via serialize_format (snake_case)' do
          get api_v4_download_thing_path(id: @endpoint.id, content_id: @place.id), params: { serialize_format: 'gpx' }

          assert_response :success
          assert_includes response.body, @place.name
          xml = Nokogiri::XML(response.body)

          assert_predicate xml.errors, :blank?
          assert_equal 1, xml.search('wpt').size
        end

        test 'download single thing as gpx via serializeFormat (camelCase)' do
          get api_v4_download_thing_path(id: @endpoint.id, content_id: @place.id), params: { serializeFormat: 'gpx' }

          assert_response :success
          assert_includes response.body, @place.name
          xml = Nokogiri::XML(response.body)

          assert_predicate xml.errors, :blank?
          assert_equal 1, xml.search('wpt').size
        end

        # #49708: the serializers print the filter and read its bounds as strings, so a relative bound
        # reaches them resolved to a time.
        test 'endpoint download resolves relative bounds before the serializer sees them' do
          serialize_config = DataCycleCore.features[:serialize].deep_dup
          download_config = DataCycleCore.features[:download].deep_dup
          DataCycleCore.features[:serialize][:serializers][:json] = true
          DataCycleCore.features[:download][:downloader][:content][:watch_list][:enabled] = true
          DataCycleCore.features[:download][:downloader][:content][:watch_list][:serializers][:json] = true
          DataCycleCore::Feature::Serialize.reload
          DataCycleCore::Feature::Download.reload

          serializer = DataCycleCore::Serialize::Serializer::Json
          serialize_watch_list = serializer.method(:serialize_watch_list)
          received_filter = nil
          capture = lambda do |**options|
            received_filter = options[:additional_data][:filter]
            serialize_watch_list.call(**options)
          end

          travel_to Time.zone.local(2026, 7, 1, 12, 0, 0) do
            serializer.stub(:serialize_watch_list, capture) do
              get api_v4_download_endpoint_path(id: @endpoint.id), params: { serializeFormat: 'json', filter: { attribute: { 'dct:modified': { in: { min: { n: 1, unit: 'year' } } } } } }
            end

            assert_response :success
            assert_equal(1.year.ago.iso8601, received_filter.dig(:attribute, :'dct:modified', :in, :min))
          end
        ensure
          DataCycleCore.features[:serialize][:serializers] = serialize_config[:serializers].deep_dup
          DataCycleCore.features[:download][:downloader] = download_config[:downloader].deep_dup
          DataCycleCore::Feature::Serialize.reload
          DataCycleCore::Feature::Download.reload
        end

        test 'content without a template download release is rejected' do
          webpage = DataCycleCore::TestPreparations.create_content(template_name: 'Webpage', data_hash: { name: 'Webpage without download release' })
          webpage.watch_lists << @endpoint

          get api_v4_download_thing_path(id: @endpoint.id, content_id: webpage.id), params: { serializeFormat: 'gpx' }

          assert_response :bad_request
        end

        test 'download single thing as gpx via serializeFormat (camelCase) over HTTP-POST' do
          post api_v4_download_thing_path(id: @endpoint.id, content_id: @place.id), params: { serializeFormat: 'gpx' }, as: :json

          assert_response :success
          assert_includes response.body, @place.name
          xml = Nokogiri::XML(response.body)

          assert_predicate xml.errors, :blank?
          assert_equal 1, xml.search('wpt').size
        end
      end
    end
  end
end
