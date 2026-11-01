# frozen_string_literal: true

require 'test_helper'
require 'json'

module DataCycleCore
  module Api
    module V1
      class RoutingTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
        before(:all) do
          DataCycleCore::Thing.delete_all
          @watch_list = DataCycleCore::TestPreparations.create_watch_list(name: 'Merkliste 1')
        end

        setup do
          sign_in(User.find_by(email: 'tester@datacycle.at'))
        end

        test '/api/v1/collections default results' do
          get api_v1_collections_path

          assert_response :success
          assert_equal 'application/json; charset=utf-8', response.content_type
          json_data = response.parsed_body

          assert_equal 1, json_data['collections'].length
        end

        test '/api/v1/collections/:id default results' do
          get api_v1_collection_path(@watch_list)

          assert_response :success
          assert_equal 'application/json; charset=utf-8', response.content_type
          json_data = response.parsed_body

          assert_equal 'Merkliste 1', json_data.dig('collection', 'name')
          assert_equal 0, json_data.dig('collection', 'items').length
        end

        # The jbuilder views render a list of partials item by item, not as json.array!(collection,
        # partial:, as:): jb patches ActionView::CollectionRenderer#render_collection, which
        # Jbuilder::CollectionRenderer inherits.
        #
        # Up to jb 0.8.2 the patch only touched a result rendered from a jb template. jb 0.9.0 asks
        # every result for its rendered_templates, so jbuilder's result, a plain Array, would raise
        # NoMethodError. An empty list never reaches the renderer, so these tests give it an item.
        test '/api/v1/collections/:id renders its items' do
          content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'Artikel auf der Merkliste' })
          watch_list = DataCycleCore::TestPreparations.create_watch_list(name: 'Merkliste 2')
          watch_list.watch_list_data_hashes.create!(thing: content)

          get api_v1_collection_path(watch_list)

          assert_response :success
          assert_equal [content.id], response.parsed_body.dig('collection', 'items').pluck('@id')
        end

        test '/api/v1/things/:id renders the assets of a content' do
          asset = upload_image('test_rgb.jpeg')
          image = DataCycleCore::TestPreparations.create_content(template_name: 'Bild', data_hash: { name: 'Bild mit Asset', asset: asset.id })

          # the v1 controllers set no ActiveStorage::Current.url_options, which the disk service needs for the asset url
          ActiveStorage::Current.stub(:url_options, { host: 'http://test.host' }) do
            get api_v1_content_path(type: 'things', id: image.id)
          end

          assert_response :success
          assets = response.parsed_body['assets'].to_a.map { |a| a.values_at('id', 'fileFormat') }

          assert_equal [[asset.id, 'image/jpeg']], assets
        end

        test '/api/v1/endpoints/:id default results' do
          post stored_filters_path, params: {
            stored_filter: {
              name: 'TestFilter'
            },
            update_filter_parameters: true
          }, headers: {
            referer: root_path
          }

          filter = User.find_by(email: 'tester@datacycle.at').stored_filters.presence&.find_by(name: 'TestFilter')

          assert_predicate filter, :present?

          assert_redirected_to root_path(stored_filter: filter.id)
          follow_redirect!

          filter.update(api: true)

          get api_v1_stored_filter_path(filter)

          assert_response :success
          assert_equal 'application/json; charset=utf-8', response.content_type
        end
      end
    end
  end
end
