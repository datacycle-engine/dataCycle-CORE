# frozen_string_literal: true

require 'test_helper'
require 'json'

module DataCycleCore
  module Api
    module V1
      # A delta request (updated_since) turns into a full delivery once the requested stored filter,
      # its linked stored filter or the collection was edited since then - see
      # SyncApi::V1::ContentsController#endpoint_changed_since?.
      class SyncApiFullDeliveryTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
        before(:all) do
          @user = User.find_by(email: 'tester@datacycle.at')
          DataCycleCore::Thing.delete_all
          @routes = Engine.routes
          @recent_content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'SyncDeltaRecent' }, user: @user)
          @old_content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'SyncDeltaOld' }, user: @user)
          @stored_filter = DataCycleCore::StoredFilter.create!(name: 'sync api full delivery test', user_id: @user.id, api: true, parameters: [template_names_filter('Artikel')])
          @linked_stored_filter = DataCycleCore::StoredFilter.create!(name: 'sync api full delivery test - linked', user_id: @user.id, api: true, parameters: [])
          @watch_list = DataCycleCore::TestPreparations.create_watch_list(name: 'SyncDeltaWatchList')
          DataCycleCore::WatchListDataHash.find_or_create_by(watch_list_id: @watch_list.id, thing_id: @recent_content.id)
          DataCycleCore::WatchListDataHash.find_or_create_by(watch_list_id: @watch_list.id, thing_id: @old_content.id)
        end

        setup do
          sign_in(@user)
          @updated_since = 1.day.ago
          @old_content.update_column(:cache_valid_since, 2.days.ago)
          @stored_filter.update_columns(linked_stored_filter_id: nil, updated_at: 2.days.ago)
          [@linked_stored_filter, @watch_list].each { |endpoint| endpoint.update_column(:updated_at, 2.days.ago) }
        end

        test 'stored filter not edited since updated_since delivers only changed contents' do
          json_data = sync_request(@stored_filter)

          assert_equal [@recent_content.id], graph_ids(json_data)
          assert_nil json_data.dig('meta', 'fullDelivery')
        end

        test 'stored filter edited since updated_since delivers all contents' do
          @stored_filter.touch

          json_data = sync_request(@stored_filter)

          assert_equal [@old_content.id, @recent_content.id].sort, graph_ids(json_data).sort
          assert json_data.dig('meta', 'fullDelivery')
        end

        test 'linked stored filter edited since updated_since delivers all contents' do
          @stored_filter.update_column(:linked_stored_filter_id, @linked_stored_filter.id)
          @linked_stored_filter.touch

          json_data = sync_request(@stored_filter)

          assert_equal 2, json_data.dig('meta', 'total')
          assert json_data.dig('meta', 'fullDelivery')
        end

        test 'without updated_since all contents are delivered without the fullDelivery flag' do
          @stored_filter.touch

          json_data = sync_request(@stored_filter, updated_since: nil)

          assert_equal 2, json_data.dig('meta', 'total')
          assert_nil json_data.dig('meta', 'fullDelivery')
        end

        test 'collection not edited since updated_since delivers only changed contents' do
          json_data = sync_request(@watch_list)

          assert_equal [@recent_content.id], graph_ids(json_data)
          assert_nil json_data.dig('meta', 'fullDelivery')
        end

        test 'collection edited since updated_since delivers all contents' do
          @watch_list.update!(description: 'changed')

          json_data = sync_request(@watch_list)

          assert_equal 2, json_data.dig('meta', 'total')
          assert json_data.dig('meta', 'fullDelivery')
        end

        test 'content assigned to a collection since updated_since delivers all contents' do
          assignment = DataCycleCore::WatchListDataHash.find_by(watch_list_id: @watch_list.id, thing_id: @old_content.id)
          assignment.destroy!
          DataCycleCore::WatchListDataHash.create!(watch_list_id: @watch_list.id, thing_id: @old_content.id)

          json_data = sync_request(@watch_list)

          assert_includes graph_ids(json_data), @old_content.id
          assert json_data.dig('meta', 'fullDelivery')
        end

        test 'index_only delivers the ids of the delta or of all contents' do
          assert_equal [@recent_content.id], sync_request(@stored_filter, index_only: true)['@graph']

          @stored_filter.touch

          assert_equal [@old_content.id, @recent_content.id].sort, sync_request(@stored_filter, index_only: true)['@graph'].sort
        end

        test 'paging a full delivery delivers all contents across the pages' do
          @stored_filter.touch

          pages = [1, 2].map { |number| sync_request(@stored_filter, page: { number:, size: 1 }) }

          assert(pages.all? { |json_data| json_data.dig('meta', 'pages') == 2 && json_data.dig('meta', 'fullDelivery') })
          assert_equal [@old_content.id, @recent_content.id].sort, pages.flat_map { |json_data| graph_ids(json_data) }.sort
        end

        test 'stored filter included via filter_ids edited since updated_since delivers all contents' do
          included_filter = create_old_filter('included', [template_names_filter('Artikel')])
          endpoint = create_old_filter('including', [reference_filter('filter_ids', included_filter)])

          assert_nil sync_request(endpoint).dig('meta', 'fullDelivery')

          included_filter.touch

          assert_equal 2, sync_request(endpoint).dig('meta', 'total')
        ensure
          [endpoint, included_filter].compact.each(&:destroy)
        end

        test 'collection included transitively edited since updated_since delivers all contents' do
          included_filter = create_old_filter('included', [reference_filter('union_filter_ids', @watch_list)])
          endpoint = create_old_filter('including', [reference_filter('filter_ids', included_filter)])

          assert_equal [@recent_content.id], graph_ids(sync_request(endpoint))

          @watch_list.touch

          json_data = sync_request(endpoint)

          assert_equal 2, json_data.dig('meta', 'total')
          assert json_data.dig('meta', 'fullDelivery')
        ensure
          [endpoint, included_filter].compact.each(&:destroy)
        end

        test 'collection included inside a union filter edited since updated_since delivers all contents' do
          endpoint = create_old_filter('union', [{ 't' => 'union', 'n' => 'union', 'v' => [[reference_filter('union_filter_ids', @watch_list)]] }])

          assert_nil sync_request(endpoint).dig('meta', 'fullDelivery')

          @watch_list.touch

          assert sync_request(endpoint).dig('meta', 'fullDelivery')
        ensure
          endpoint&.destroy
        end

        test 'deleting the linked stored filter in the backend delivers all contents' do
          linked_filter = create_old_filter('deleted linked', [])
          @stored_filter.update_column(:linked_stored_filter_id, linked_filter.id)

          delete stored_filter_path(linked_filter.id)

          assert sync_request(@stored_filter).dig('meta', 'fullDelivery')
        ensure
          linked_filter&.destroy
        end

        test 'destroying the linked stored filter delivers all contents' do
          linked_filter = create_old_filter('destroyed linked', [])
          @stored_filter.update_column(:linked_stored_filter_id, linked_filter.id)

          linked_filter.destroy!

          assert sync_request(@stored_filter).dig('meta', 'fullDelivery')
        end

        test 'linked stored filter edit expires the cached relations of unchanged contents' do
          poi = DataCycleCore::DummyDataHelper.create_data('poi')
          image = poi.image.first
          @linked_stored_filter.update!(parameters: [template_names_filter('Artikel')])
          relation_filter = DataCycleCore::StoredFilter.create!(name: 'sync api full delivery test - relations', user_id: @user.id, api: true, linked_stored_filter_id: @linked_stored_filter.id, parameters: [template_names_filter('POI')])

          assert_empty image_ids(sync_request(relation_filter, updated_since: nil))

          @linked_stored_filter.update!(parameters: [template_names_filter('Bild')])

          assert_equal [image.id], image_ids(sync_request(relation_filter, updated_since: nil))
        ensure
          relation_filter&.destroy
          [poi, image].compact.each { |content| content.destroy(save_history: false) }
          @linked_stored_filter.update!(parameters: [])
        end

        private

        def template_names_filter(template_name)
          { 'c' => 'd', 't' => 'template_names', 'v' => [template_name] }
        end

        def reference_filter(type, collection)
          { 'c' => 'a', 'm' => 'i', 'n' => type, 't' => type, 'v' => [collection.id] }
        end

        def create_old_filter(name, parameters)
          filter = DataCycleCore::StoredFilter.create!(name: "sync api full delivery test - #{name}", user_id: @user.id, api: true, parameters:)
          filter.update_column(:updated_at, 2.days.ago)
          filter
        end

        def image_ids(json_data)
          json_data['@graph'].sole.dig('de', 'image')
        end

        # POST with query parameters, the way the dc-sync connector requests its pages
        def sync_request(endpoint, updated_since: @updated_since.iso8601, **params)
          post sync_api_v1_stored_filter_path(id: endpoint.id, **{ updated_since: }.compact, **params)

          assert_response :success

          response.parsed_body
        end

        def graph_ids(json_data)
          json_data['@graph'].map { |content| content.dig('de', 'id') }
        end
      end
    end
  end
end
