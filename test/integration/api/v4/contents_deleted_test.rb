# frozen_string_literal: true

require 'v4/base'

module DataCycleCore
  module Api
    module V4
      # GET/POST /api/v4/things/deleted -- the deleted contents, most recently deleted first.
      class ContentsDeletedTest < DataCycleCore::V4::Base
        before(:all) do
          @user = User.find_by(email: 'tester@datacycle.at')
          @user.update!(access_token: SecureRandom.hex) if @user.access_token.blank?

          @deleted_ids_newest_first = [1, 2, 3].map do |minutes_ago|
            content = DataCycleCore::V4::DummyDataHelper.create_data('poi')
            content.destroy_content(save_time: minutes_ago.minutes.ago)
            content.id
          end
        end

        test 'page[size] and page[number] page by number, with total, page count and links' do
          get api_v4_contents_deleted_path(page: { size: 2, number: 2 })

          assert_response :success
          json_data = response.parsed_body

          assert_equal [@deleted_ids_newest_first.third], json_data['@graph'].pluck('@id')
          assert_equal({ 'total' => 3, 'pages' => 2 }, json_data['meta'])
          assert json_data.key?('links')
        end

        # ContentsController#deleted set no @pagination_url, so ThingRendererV4.api_page_link had no
        # url helper to call and every prev/next link of this list came back null.
        test 'page links point at the neighbouring pages' do
          get api_v4_contents_deleted_path(page: { size: 1, number: 2 })

          links = response.parsed_body['links']

          assert_equal api_v4_contents_deleted_url(page: { number: 1, size: 1 }), links['prev']
          assert_equal api_v4_contents_deleted_url(page: { number: 3, size: 1 }), links['next']
        end

        # ApiBaseController#apply_paging answers page[limit] with a plain relation. It lacks the
        # page-number methods the links and the page count were built from, so pageLimit, which the
        # OpenAPI document advertises, answered with NoMethodError. Its own count stops at the
        # limit, so the total has to come from the unlimited query.
        test 'page[limit] and page[offset] return a slice with the full total and no page links' do
          get api_v4_contents_deleted_path(page: { limit: 1, offset: 1 })

          assert_response :success
          json_data = response.parsed_body

          assert_equal [@deleted_ids_newest_first.second], json_data['@graph'].pluck('@id')
          assert_equal({ 'total' => 3 }, json_data['meta'])
          assert_not json_data.key?('links')
        end

        # One value for every parameter Paths::Contents#deleted_parameters documents: the document
        # used to advertise pageLimit while this endpoint answered it with NoMethodError.
        DOCUMENTED_PARAM_VALUES = {
          'filter' => { 'attribute' => { 'dct:deleted' => { 'in' => { 'min' => '2020-01-01' } } } },
          'page[size]' => '1',
          'page[number]' => '1',
          'page[offset]' => '0',
          'page[limit]' => '1',
          'section[meta]' => '1',
          'token' => nil # filled in per request from the signed-in user
        }.freeze

        test 'the documented getDeletedThings parameters are exactly the ones covered here' do
          documented = DataCycleCore::OpenApi::Paths::Contents.deleted.dig('get', 'parameters').map do |param|
            param.fetch('name') { DataCycleCore::OpenApi::Components::Parameters.all.fetch(param['$ref'].split('/').last)['name'] }
          end

          assert_equal documented.sort, DOCUMENTED_PARAM_VALUES.keys.sort,
                       'a parameter was added to or removed from the document without revisiting this test'
        end

        test 'GET /api/v4/things/deleted accepts every parameter the document advertises' do
          get api_v4_contents_deleted_path, params: DOCUMENTED_PARAM_VALUES.merge('token' => @user.access_token)

          assert_response :success, "a documented parameter was rejected: #{response.body}"
        end
      end
    end
  end
end
