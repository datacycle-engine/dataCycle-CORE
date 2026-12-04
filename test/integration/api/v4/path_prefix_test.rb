# frozen_string_literal: true

require 'v4/base'

module DataCycleCore
  module Api
    module V4
      # The optional (/:api_subversion) route segment accepts any value and ignores it, because external
      # clients still request /api/v4/endpoints/things/{id} (#53792; see ApiBeforeActions#url_options).
      # A prefixed request answers like the same request without the prefix, and each URL it builds
      # points at its resource: an equal answer alone would also pass if both requests built the same
      # wrong URL, as a positional URL helper does when it fills the prefix segment with the first argument.
      class PathPrefixTest < DataCycleCore::V4::Base
        PREFIX = 'foo'
        ONE_PER_PAGE = { size: 1 }.freeze

        before(:all) do
          user = User.find_by(email: 'tester@datacycle.at')
          @content = DataCycleCore::V4::DummyDataHelper.create_data('poi')
          @concept_scheme = DataCycleCore::ConceptScheme.find_by(name: 'Tags')
          @endpoint = DataCycleCore::StoredFilter.create!(name: 'path prefix endpoint', user:, api: true, language: ['de'])
          DataCycleCore::StoredFilter.create!(name: 'path prefix endpoint 2', user:, api: true, language: ['de'])
          @watch_list = DataCycleCore::TestPreparations.create_watch_list(name: 'path prefix collection')
          DataCycleCore::TestPreparations.create_watch_list(name: 'path prefix collection 2')
        end

        test 'GET /api/v4/endpoints/things/:id answers like /api/v4/things/:id' do
          json = assert_prefix_ignored(api_v4_thing_path(id: @content.id, fields: 'dc:entityUrl'), prefix: 'endpoints')

          assert_url_path("/api/v4/things/#{@content.id}", json.dig('@graph', 0, 'dc:entityUrl'))
        end

        test 'concepts: dc:entityUrl and page links' do
          json = assert_prefix_ignored(classifications_api_v4_concept_scheme_path(id: @concept_scheme.id, page: ONE_PER_PAGE))
          concept = json['@graph'].first

          assert_url_path("/api/v4/concept_schemes/#{@concept_scheme.id}/concepts/#{concept['@id']}", concept['dc:entityUrl'])
          assert_url_path("/api/v4/concept_schemes/#{@concept_scheme.id}/concepts", json.dig('links', 'next'))
        end

        test 'concept scheme: dc:entityUrl and dc:hasConcept' do
          json = assert_prefix_ignored(api_v4_concept_scheme_path(id: @concept_scheme.id))
          scheme = json['@graph'].first

          assert_url_path("/api/v4/concept_schemes/#{@concept_scheme.id}", scheme['dc:entityUrl'])
          assert_url_path("/api/v4/concept_schemes/#{@concept_scheme.id}/concepts", scheme['dc:hasConcept'])
        end

        test 'concept schemes: page links' do
          json = assert_prefix_ignored(api_v4_concept_schemes_path(page: ONE_PER_PAGE))

          assert_url_path('/api/v4/concept_schemes', json.dig('links', 'next'))
        end

        test 'facets: concept dc:entityUrl and page links' do
          json = assert_prefix_ignored(api_v4_facets_path(id: @endpoint.id, classification_tree_label_id: @concept_scheme.id, page: ONE_PER_PAGE))
          concept = json['@graph'].first

          assert_url_path("/api/v4/concept_schemes/#{@concept_scheme.id}/concepts/#{concept['@id']}", concept['dc:entityUrl'])
          assert_url_path("/api/v4/endpoints/#{@endpoint.id}/facets/#{@concept_scheme.id}", json.dig('links', 'next'))
        end

        test 'endpoint contents: dc:entityUrl and page links' do
          json = assert_prefix_ignored(api_v4_stored_filter_path(id: @endpoint.id, fields: 'dc:entityUrl', page: ONE_PER_PAGE))
          thing = json['@graph'].first

          assert_url_path("/api/v4/things/#{thing['@id']}", thing['dc:entityUrl'])
          assert_url_path("/api/v4/endpoints/#{@endpoint.id}", json.dig('links', 'next'))
        end

        test 'endpoints: dc:entityUrl and page links' do
          json = assert_prefix_ignored(api_v4_endpoints_path(page: ONE_PER_PAGE))
          endpoint = json['@graph'].first

          assert_url_path("/api/v4/endpoints/#{endpoint['@id']}", endpoint['dc:entityUrl'])
          assert_url_path('/api/v4/endpoints', json.dig('links', 'next'))
        end

        test 'collections: dc:entityUrl and page links' do
          json = assert_prefix_ignored(api_v4_collections_path(page: ONE_PER_PAGE))
          collection = json['@graph'].first

          assert_url_path("/api/v4/collections/#{collection['@id']}", collection['dc:entityUrl'])
          assert_url_path('/api/v4/collections', json.dig('links', 'next'))
        end

        test 'redirects leave the prefix behind' do
          external_system = DataCycleCore::ExternalSystem.first
          @content.update(external_source_id: external_system.id, external_key: 'path-prefix-key')

          {
            "/api/v4/#{PREFIX}/collections/#{@watch_list.id}" => "/api/v4/endpoints/#{@watch_list.id}",
            "/api/v4/#{PREFIX}/universal/#{@content.id}" => "/api/v4/things/#{@content.id}",
            "/api/v4/#{PREFIX}/external_sources/#{external_system.id}/path-prefix-key" => "/api/v4/things/#{@content.id}"
          }.each do |path, target|
            get path

            assert_response :redirect
            assert_url_path(target, response.location)
            assert_nil(Rack::Utils.parse_query(URI(response.location).query)['api_subversion'], path)
          end
        end

        test 'a prefixed request carries the Deprecation and Sunset headers, an unprefixed one neither' do
          get "/api/v4/endpoints/things/#{@content.id}"

          assert_response :success
          assert_equal '@1796083200', response.headers['Deprecation']
          assert_equal 'Mon, 01 Mar 2027 00:00:00 GMT', response.headers['Sunset']

          get "/api/v4/things/#{@content.id}"

          assert_response :success
          assert_nil response.headers['Deprecation']
          assert_nil response.headers['Sunset']
        end

        private

        # The prefixed request goes first: the APIv4 cache keys carry no prefix, so the second request
        # answers from the payloads the first one cached, and the URLs asserted on the returned response
        # have to come from the prefixed render.
        #
        # @param path [String] an /api/v4/... path without the prefix
        # @return [Hash] the response to the prefixed request
        def assert_prefix_ignored(path, prefix: PREFIX)
          get path.sub(%r{\A/api/v4/}, "/api/v4/#{prefix}/")

          assert_response :success
          prefixed = response.parsed_body

          get path

          assert_response :success
          assert_equal(response.parsed_body, prefixed)

          prefixed
        end

        # Literal paths rather than route helpers: after a request, the helpers here build URLs with that
        # request's URL options, so they would share whatever the response got wrong.
        def assert_url_path(expected, url)
          assert_not_nil(url)
          assert_equal(expected, URI(url).path)
        end
      end
    end
  end
end
