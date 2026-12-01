# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Api
    module V4
      # The linked stored filter of an endpoint and the forced api_linked user filters, which decide the
      # linked contents an APIv4 render shows.
      class LinkedStoredFilterTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
        include DataCycleCore::ApiV4Helper

        before(:all) do
          DataCycleCore::Thing.delete_all
          @routes = Engine.routes
          @test_content = DataCycleCore::DummyDataHelper.create_data('tour')
          @previous_user_filters = DataCycleCore.user_filters.deep_dup
          perform_enqueued_jobs
        end

        setup do
          sign_in(User.find_by(email: 'tester@datacycle.at'))
        end

        teardown do
          DataCycleCore.user_filters = @previous_user_filters
        end

        # the image of the test POI is higher than 1000px, so these parameters leave it out
        def below_1000px_parameters
          [{
            'c' => 'a',
            'm' => 'i',
            'n' => 'height',
            'q' => 'numeric',
            't' => 'advanced_attributes',
            'v' => { 'max' => '1000', 'min' => '' }
          }]
        end

        # @param cache_ttl [Integer, nil] minutes; a filter with one builds its result cache on create
        def add_linked_filter(parameters, cache_ttl: nil)
          DataCycleCore::StoredFilter.create(
            name: 'linked contents',
            user_id: DataCycleCore::User.find_by(email: 'tester@datacycle.at').id,
            language: ['de'],
            parameters:,
            cache_ttl:,
            api: false
          )
        end

        def add_endpoint_with_linked_filter(linked_filter, name = 'Test-POI')
          endpoint = add_fulltext_filter(name)
          endpoint.update(linked_stored_filter_id: linked_filter.id)
          endpoint
        end

        def linked_images_of_test_poi(endpoint)
          get api_v4_stored_filter_path(id: endpoint.id, include: 'image,poi.image')
          response.parsed_body['@graph'].detect { |i| i['name'] == 'Test-POI' }['image']
        end

        test '/api/v4/endpoints/:uuid with a valid stored_filter and filter for linked' do
          height_filter = add_linked_filter(below_1000px_parameters)
          poi_name = 'Test-POI'
          fulltext_filter = add_fulltext_filter(poi_name)
          fulltext_filter.linked_stored_filter_id = height_filter.id
          fulltext_filter.save

          get api_v4_stored_filter_path(id: fulltext_filter.id, include: 'image,poi.image')

          assert_equal('application/json; charset=utf-8', response.content_type)
          json_data = response.parsed_body

          assert_equal(1, json_data['@graph'].size)
          assert_equal(1, json_data['meta']['total'].to_i)
          assert(json_data.key?('links'))

          poi = json_data['@graph'].detect { |i| i['name'] == poi_name }

          assert_nil(poi['image'])
        end

        # #53458: rendered contents are cached for a year, linked contents included, under a key that
        # named the linked filter by its id alone - an image cached before an edit stayed after it
        test '/api/v4/endpoints/:uuid renders linked contents through the linked stored filter as last edited' do
          linked_filter = add_linked_filter([])
          endpoint = add_endpoint_with_linked_filter(linked_filter)

          assert_equal(1, linked_images_of_test_poi(endpoint)&.size)

          linked_filter.update(parameters: below_1000px_parameters)

          assert_nil(linked_images_of_test_poi(endpoint))
        end

        test '/api/v4/endpoints/:uuid renders linked contents through the linked stored filter as rewritten without updated_at' do
          # as Collection.remove_concept_id_from_parameters does when a concept is deleted
          linked_filter = add_linked_filter([])
          endpoint = add_endpoint_with_linked_filter(linked_filter)

          assert_equal(1, linked_images_of_test_poi(endpoint)&.size)

          linked_filter.update_columns(parameters: below_1000px_parameters)

          assert_nil(linked_images_of_test_poi(endpoint))
        end

        test '/api/v4/endpoints/:uuid renders linked contents through a filter the linked stored filter takes in as last edited' do
          taken_in = add_linked_filter([])
          endpoint = add_endpoint_with_linked_filter(add_linked_filter([{ 'c' => 'a', 'm' => 'i', 'n' => 'Union_filter_ids', 't' => 'union_filter_ids', 'v' => [taken_in.id] }]))

          assert_equal(1, linked_images_of_test_poi(endpoint)&.size)

          taken_in.update(parameters: below_1000px_parameters)

          assert_nil(linked_images_of_test_poi(endpoint))
        end

        # a valid result cache stands in for the parameters, so an edit takes effect with the next rebuild,
        # and the renders between the two must not outlive it
        test '/api/v4/endpoints/:uuid renders linked contents through the result cache of the linked stored filter as last rebuilt' do
          linked_filter = add_linked_filter([], cache_ttl: 60)
          endpoint = add_endpoint_with_linked_filter(linked_filter)
          linked_filter.update(parameters: below_1000px_parameters)

          assert_equal(1, linked_images_of_test_poi(endpoint)&.size)

          linked_filter.rebuild_cache!

          assert_nil(linked_images_of_test_poi(endpoint))
        end

        test '/api/v4/endpoints/:uuid renders linked contents through the result cache of a filter the linked stored filter takes in as last rebuilt' do
          taken_in = add_linked_filter([], cache_ttl: 60)
          endpoint = add_endpoint_with_linked_filter(add_linked_filter([{ 'c' => 'a', 'm' => 'i', 'n' => 'Union_filter_ids', 't' => 'union_filter_ids', 'v' => [taken_in.id] }]))
          taken_in.update(parameters: below_1000px_parameters)

          assert_equal(1, linked_images_of_test_poi(endpoint)&.size)

          taken_in.rebuild_cache!

          assert_nil(linked_images_of_test_poi(endpoint))
        end

        test '/api/v4/endpoints/:uuid filters the links inside an embedded content through its own linked stored filter' do
          image = DataCycleCore::Thing.where(template_name: 'POI').detect { |poi| poi.name == 'Test-POI' }.image.first
          host = perform_enqueued_jobs do # the fulltext endpoints find it through the search index
            DataCycleCore::TestPreparations.create_content(
              template_name: 'POI',
              data_hash: { name: 'Embedded link host', additional_information: [{ name: 'Embedded with a link', image: [image.id] }] }
            )
          end
          embedded_images = lambda do |endpoint|
            get api_v4_stored_filter_path(id: endpoint.id, include: 'dc:additionalInformation')
            response.parsed_body['@graph'].detect { |i| i['@id'] == host.id }.dig('dc:additionalInformation', 0, 'image')
          end

          # the embedded content is cached on its own, under a key that has to carry the linked filter as well
          assert_equal([image.id], embedded_images.call(add_fulltext_filter(host.name))&.pluck('@id'))
          assert_nil(embedded_images.call(add_endpoint_with_linked_filter(add_linked_filter(below_1000px_parameters), host.name)))
        end

        test '/api/v4/endpoints/:uuid with a linked stored filter keeps users apart whose api_linked user_filters differ' do
          DataCycleCore.user_filters = DataCycleCore::ApiV4Helper.poi_only_linked_user_filter
          endpoint = add_endpoint_with_linked_filter(add_linked_filter([]))

          # a super_admin is outside the filter's admin segment and sees the image
          sign_in(User.find_by(email: 'admin@datacycle.at'))

          assert_equal(1, linked_images_of_test_poi(endpoint)&.size)

          sign_in(User.find_by(email: 'tester@datacycle.at'))

          assert_nil(linked_images_of_test_poi(endpoint))
        end

        test '/api/v4/endpoints/:uuid forced api_linked user_filter filters linked contents' do
          poi_name = 'Test-POI'
          fulltext_filter = add_fulltext_filter(poi_name)

          # baseline: without a forced api_linked user_filter the linked image is rendered
          get api_v4_stored_filter_path(id: fulltext_filter.id, include: 'image,poi.image')
          json_data = response.parsed_body
          poi = json_data['@graph'].detect { |i| i['name'] == poi_name }

          assert_equal(1, json_data['@graph'].size)
          assert_equal(1, poi['image']&.size)

          # forced api_linked user_filter restricting linked contents to the POI content type filters out the (non-POI) images
          DataCycleCore.user_filters = DataCycleCore::ApiV4Helper.poi_only_linked_user_filter

          get api_v4_stored_filter_path(id: fulltext_filter.id, include: 'image,poi.image')
          json_data = response.parsed_body
          poi = json_data['@graph'].detect { |i| i['name'] == poi_name }

          # the main result (api scope) is unaffected, but the linked image is filtered out by the forced api_linked filter
          assert_equal(1, json_data['@graph'].size)
          assert_nil(poi['image'])
        end

        test '/api/v4/things/:id forced api_linked user_filter filters linked contents of a single content' do
          # regression for #49238: the single-content show endpoint must apply forced api_linked user_filters
          # to linked contents (e.g. hide closed-data images), just like the collection endpoint does

          # baseline: without a forced api_linked user_filter the linked image is rendered
          get api_v4_thing_path(id: @test_content.id, include: 'image')
          content = response.parsed_body['@graph'].first

          assert_equal(@test_content.id, content['@id'])
          assert_equal(1, content['image']&.size)

          # forced api_linked user_filter restricting linked contents to the POI content type filters out the (non-POI) image
          DataCycleCore.user_filters = DataCycleCore::ApiV4Helper.poi_only_linked_user_filter

          get api_v4_thing_path(id: @test_content.id, include: 'image')
          content = response.parsed_body['@graph'].first

          # the requested content itself is unaffected (api scope), but its linked image is filtered out by the forced api_linked filter
          assert_equal(@test_content.id, content['@id'])
          assert_nil(content['image'])
        end

        test '/api/v4/endpoints/:uuid forced api_linked user_filter sets a generated id when collection has no linked_stored_filter' do
          user = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
          collection = DataCycleCore::StoredFilter.create(
            name: 'no linked filter',
            user_id: user.id,
            language: ['de'],
            api: true
          )

          assert_nil(collection.linked_stored_filter_id)
          assert_nil(collection.linked_stored_filter)

          DataCycleCore.user_filters = DataCycleCore::ApiV4Helper.poi_only_linked_user_filter

          controller = DataCycleCore::Api::V4::StoredFiltersController.new
          controller.define_singleton_method(:current_user) { user }

          linked_filter = controller.send(:linked_stored_filter, collection)
          expected_id = DataCycleCore::UuidService.generate(collection.id, "#{user.user_filters('api_linked').join(',')}/#{user.id}")

          assert_equal(expected_id, linked_filter.id)
          assert(linked_filter.user_filter_parameters.any? { |f| f['c'] == 'uf' })
        end
      end
    end
  end
end
