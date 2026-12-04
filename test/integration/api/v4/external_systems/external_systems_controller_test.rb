# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'

module DataCycleCore
  module Api
    module V4
      module ExternalSystems
        class ExternalSystemsControllerTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
          before(:all) do
            @routes = Engine.routes
            @external_system = DataCycleCore::ExternalSystem.first || Struct.new(:id, :identifier).new(1, 'test-external')
            @content = create_content('Timeseries', { name: 'TS Test', external_key: 'ts-test', external_source_id: @external_system.id })
            @current_user = User.find_by(email: 'tester@datacycle.at')
          end

          setup do
            sign_in(@current_user)
          end

          # the module_base of a feratel system whose live search answers with one key
          module LiveSearch
            class Endpoint
              KEY = 'COV-LIVE-KEY'

              def initialize(**)
              end

              def search_availabilities
                [{ 'id' => KEY, 'base_price' => 42 }]
              end
            end
          end

          # yields a JSON-LD push whose create only records the locale it writes in
          def stub_json_ld_push
            external_system = DataCycleCore::ExternalSystem.find_or_create_by!(identifier: 'cov-json-ld-push') do |es|
              es.name = 'Cov JSON-LD Push'
              es.config = { 'api_strategy' => 'DataCycleCore::Generic::DataCycleApiV4::Webhook' }
            end
            strategy = DataCycleCore::Generic::DataCycleApiV4::Webhook.new(external_system, nil, nil, nil)
            written_in = []
            strategy.define_singleton_method(:create) do |_data, _external_system, _current_user|
              written_in << I18n.locale
              { success: true }
            end

            DataCycleCore::Generic::DataCycleApiV4::Webhook.stub(:new, strategy) { yield external_system, written_in }
          end

          test 'timeseries endpoint with attribute does not forward attacker-supplied keys' do
            payload = { 'data' => [['2026-04-30T12:00:00Z', 42]], 'admin' => { 'evil' => '1' } }
            mock_method = Minitest::Mock.new
            mock_method.expect :call, {
              meta: {
                thing_id: @content.id,
                processed: {
                  inserted: 1,
                  duplicates: 0
                }
              }
            } do |_content, data|
              assert_equal 1, data.size
              assert_equal 'series', data[0][:property]
              assert_equal '2026-04-30T12:00:00Z', data[0][:timestamp]
              assert_equal 42, data[0][:value]
              assert_equal @content.id, data[0][:thing_id]
            end

            DataCycleCore::Timeseries.stub :create_all, mock_method do
              patch api_v4_external_source_timeseries_path(external_source_id: @external_system.id, external_key: @content.external_key, attribute: 'series'), params: payload, as: :json

              assert_response :accepted
            end
            mock_method.verify
          end

          test 'timeseries endpoint without attribute does not forward attacker-supplied keys' do
            payload = { 'series' => [['2026-04-30T12:00:00Z', 42]], 'admin' => { 'evil' => '1' } }
            mock_method = Minitest::Mock.new
            mock_method.expect :call, {
              meta: {
                thing_id: @content.id,
                processed: {
                  inserted: 1,
                  duplicates: 0
                }
              }
            } do |_content, data|
              assert_equal 1, data.size
              assert_equal 'series', data[0][:property]
              assert_equal '2026-04-30T12:00:00Z', data[0][:timestamp]
              assert_equal 42, data[0][:value]
              assert_equal @content.id, data[0][:thing_id]
            end

            DataCycleCore::Timeseries.stub :create_all, mock_method do
              patch api_v4_external_source_timeseries_bulk_path(external_source_id: @external_system.id, external_key: @content.external_key), params: payload, as: :json

              assert_response :accepted
            end
            mock_method.verify
          end

          test 'timeseries endpoint collapses repeated values end-to-end, through the real create_all path' do
            patch api_v4_external_source_timeseries_path(external_source_id: @external_system.id, external_key: @content.external_key, attribute: 'series_collapsed'),
                  params: { 'data' => [['2026-05-01T10:00:00Z', 7]] }, as: :json

            assert_response :accepted

            patch api_v4_external_source_timeseries_path(external_source_id: @external_system.id, external_key: @content.external_key, attribute: 'series_collapsed'),
                  params: { 'data' => [['2026-05-01T10:01:00Z', 7]] }, as: :json

            assert_response :accepted

            rows = DataCycleCore::Timeseries.where(thing_id: @content.id, property: 'series_collapsed').order(:timestamp)

            assert_equal 2, rows.size
            assert_equal [0, 2], rows.map(&:redundant_count)
          end

          # ---- timeseries guard branches ----
          test 'timeseries returns not found for an unknown external key' do
            patch api_v4_external_source_timeseries_path(external_source_id: @external_system.id, external_key: 'does-not-exist', attribute: 'series'),
                  params: { 'series' => [['2026-04-30T12:00:00Z', 42]] }, as: :json

            assert_response :not_found
          end

          test 'timeseries returns not found for an attribute the content does not have' do
            patch api_v4_external_source_timeseries_path(external_source_id: @external_system.id, external_key: @content.external_key, attribute: 'notaproperty'),
                  params: { 'notaproperty' => [['2026-04-30T12:00:00Z', 42]] }, as: :json

            assert_response :not_found
          end

          test 'timeseries returns no content when no data is supplied' do
            patch api_v4_external_source_timeseries_bulk_path(external_source_id: @external_system.id, external_key: @content.external_key),
                  params: {}, as: :json

            assert_response :no_content
          end

          # ---- content_request guard branches (create / demote) ----
          test 'create returns endpoint not active when the external system has no api strategy' do
            es = DataCycleCore::ExternalSystem.create!(name: 'Cov No Strategy', identifier: 'cov-no-strategy', config: {})

            post api_v4_path(external_source_id: es.id), params: { '@graph' => [{ 'name' => 'x' }] }, as: :json

            assert_response :not_found
            assert_equal 'endpoint not active', response.parsed_body['error']
          end

          # a deactivated system may not push contents in, and the pusher gets a 409, not a 500 (#52097)
          test 'create refuses a push from a deactivated external system with conflict' do
            es = DataCycleCore::ExternalSystem.create!(
              name: 'Cov Deactivated Push',
              identifier: 'cov-deactivated-push',
              deactivated: true,
              config: { 'api_strategy' => 'DataCycleCore::Generic::Common::Webhook' }
            )

            post api_v4_path(external_source_id: es.id), params: { '@graph' => [{ 'name' => 'x' }] }, as: :json

            assert_response :conflict
            assert_includes response.parsed_body.dig('errors', 0, 'detail'), 'Cov Deactivated Push'
          end

          test 'demote returns endpoint not active when the external system has no api strategy' do
            es = DataCycleCore::ExternalSystem.create!(name: 'Cov No Strategy Demote', identifier: 'cov-no-strategy-demote', config: {})

            patch api_v4_demote_path(external_source_id: es.id), params: { '@graph' => [{ 'name' => 'x' }] }, as: :json

            assert_response :not_found
          end

          test 'content request rejects an invalid locale' do
            es = DataCycleCore::ExternalSystem.find_by(identifier: 'test-system-1') # configured with an api_strategy

            post api_v4_path(external_source_id: es.id),
                 params: { '@context' => { '@language' => 'xx' }, '@graph' => [{ 'name' => 'x' }] }, as: :json

            assert_response :bad_request
          end

          test 'content request rejects a language the JSON-LD push would not write' do
            stub_json_ld_push do |external_system, written_in|
              [
                ['?language=en', {}, '?language=en'],
                ['?locale=en', {}, '?locale=en'],
                ['', { '@language' => 'en' }, '@language=en']
              ].each do |query, item, named|
                post "#{api_v4_path(external_source_id: external_system.id)}#{query}", params: { '@graph' => [item.merge('name' => 'x')] }, as: :json

                assert_response :bad_request
                assert_equal "Set the language to write via @context.@language. This request would write 'de' and does not read #{named}.", response.parsed_body['error']
              end

              assert_empty written_in
            end
          end

          test 'content request tells a delete or demote that it applies to all languages' do
            stub_json_ld_push do |external_system|
              delete "#{api_v4_external_sources_delete_path(external_source_id: external_system.id)}?language=en", params: { '@graph' => [{ '@id' => 'x' }] }, as: :json

              assert_response :bad_request
              assert_equal 'A delete applies to the content in all languages and does not read ?language=en.', response.parsed_body['error']

              patch "#{api_v4_demote_path(external_source_id: external_system.id)}?language=en", params: { '@graph' => [{ 'ids' => ['x'] }] }, as: :json

              assert_response :bad_request
              assert_equal 'A demote applies to the content in all languages and does not read ?language=en.', response.parsed_body['error']
            end
          end

          test 'content request accepts a language that matches the one it writes' do
            stub_json_ld_push do |external_system, written_in|
              post "#{api_v4_path(external_source_id: external_system.id)}?language=de", params: { '@graph' => [{ 'name' => 'x' }] }, as: :json

              assert_response :success

              post "#{api_v4_path(external_source_id: external_system.id)}?language=en",
                   params: { '@context' => { '@language' => 'en' }, '@graph' => [{ '@language' => 'en', 'name' => 'x' }] }, as: :json

              assert_response :success
              assert_equal [:de, :en], written_in
            end
          end

          test 'content request reads @context.@language from the array the API renders' do
            stub_json_ld_push do |external_system, written_in|
              post api_v4_path(external_source_id: external_system.id),
                   params: { '@context' => ['https://schema.org/', { '@language' => 'en' }], '@graph' => [{ 'name' => 'x' }] }, as: :json

              assert_response :success

              post api_v4_path(external_source_id: external_system.id), params: { '@context' => 'https://schema.org/', '@graph' => [{ 'name' => 'x' }] }, as: :json

              assert_response :success
              assert_equal [:en, :de], written_in
            end
          end

          test 'content request leaves the language parameters of other strategies alone' do
            es = DataCycleCore::ExternalSystem.find_by(identifier: 'test-system-1') # configured with DataCycleCore::Generic::ExternalLink::Webhook
            strategy = DataCycleCore::Generic::ExternalLink::Webhook.new(es, nil, nil, nil)
            strategy.define_singleton_method(:update) { |_data, _external_system| { update: 'x' } }

            DataCycleCore::Generic::ExternalLink::Webhook.stub(:new, strategy) do
              patch "#{api_v4_external_sources_update_path(external_source_id: es.id)}?locale=en", params: { '@graph' => [{ 'name' => 'x' }] }, as: :json
            end

            assert_response :success
          end

          # ---- feratel-only endpoints reject non-feratel / invalid input ----
          test 'search_availability is only available for feratel data' do
            es = DataCycleCore::ExternalSystem.create!(name: 'Cov Search', identifier: 'cov-search')

            get api_v4_external_source_search_availability_path(external_source_id: es.id)

            assert_response :bad_request
            assert_equal 'Only available for Feratel data.', response.parsed_body['error']
          end

          test 'search_availability finds the content holding a live result key, whichever system imported it' do
            feratel = DataCycleCore::ExternalSystem.find_or_create_by!(identifier: 'feratel') { |es| es.name = 'Cov Feratel' }
            feratel.update!(module_base: LiveSearch.name, credentials: [{ 'user' => 'cov' }])
            importer = DataCycleCore::ExternalSystem.create!(name: 'Cov Feratel Import', identifier: 'cov-feratel-import')
            content = create_content('Artikel', { name: "Cov Live #{SecureRandom.hex(4)}" })
            content.update!(external_source_id: importer.id, external_key: LiveSearch::Endpoint::KEY)

            get api_v4_external_source_search_availability_path(external_source_id: feratel.id)

            assert_response :success
            assert_equal [content.id], response.parsed_body['@graph'].pluck('@id')
          end

          test 'search_additional_service is only available for feratel data' do
            es = DataCycleCore::ExternalSystem.create!(name: 'Cov Search AS', identifier: 'cov-search-as')

            get api_v4_external_source_search_additional_service_path(external_source_id: es.id)

            assert_response :bad_request
          end

          test 'facets_feratel_locations rejects an invalid type' do
            es = DataCycleCore::ExternalSystem.create!(name: 'Cov Facets', identifier: 'cov-facets')

            get api_v4_external_source_facets_feratel_locations_path(external_source_id: es.id, type: 'invalid')

            assert_response :bad_request
          end
        end
      end
    end
  end
end
