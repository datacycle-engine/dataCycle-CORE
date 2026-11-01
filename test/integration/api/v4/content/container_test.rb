# frozen_string_literal: true

require 'test_helper'
require 'json'

module DataCycleCore
  module Api
    module V4
      module Content
        class ContainerTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
          include DataCycleCore::ApiV4Helper

          before(:all) do
            @routes = Engine.routes
            @article = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'LifeCycleTestArtikel' })
            @container = DataCycleCore::TestPreparations.create_content(template_name: 'Container', data_hash: { name: 'TestContainer' })
            @article.is_part_of = @container.id
            @article.set_data_hash(data_hash: { name: }, prevent_history: true)
            @article.save
          end

          setup do
            sign_in(User.find_by(email: 'tester@datacycle.at'))
          end

          test 'container at /api/v4/things/:id serializes with attribute hasPart' do
            get api_v4_thing_path(id: @container.id)

            assert_response :success
            assert_equal('application/json; charset=utf-8', response.content_type)
            json_data = response.parsed_body
            json_data = json_data['@graph'].first

            header = json_data.slice(*full_header_attributes)
            data = full_header_data(@container)

            assert_equal(header, data)
            assert_compact_header(json_data['hasPart'])
          end

          test 'container expands with include=hasPart ' do
            get api_v4_thing_path(id: @container.id, include: 'hasPart')

            assert_response :success
            assert_equal('application/json; charset=utf-8', response.content_type)
            json_data = response.parsed_body
            json_data = json_data['@graph'].first

            header = json_data.slice(*full_header_attributes)
            data = full_header_data(@container)

            assert_equal(header, data)

            header = json_data.dig('hasPart', 0).slice(*full_header_attributes)
            data = full_header_data(@article)

            assert_equal(header, data)
          end

          test 'isPartOf survives a warm parent fragment' do
            # _container_parent_properties.jb assigned json['isPartOf'] inside its Rails.cache.fetch, so
            # a hit ran no assignment and the attribute went missing. Two different include lists are
            # what exposes it: the outer contents/show.jb entry is keyed by the include list, the parent
            # fragment's own key is not, so only the second request reaches the partial on a warm cache.
            get api_v4_thing_path(id: @article.id, include: 'isPartOf')

            assert_response :success
            assert_equal(@container.id, response.parsed_body.dig('@graph', 0, 'isPartOf', '@id'))

            get api_v4_thing_path(id: @article.id, include: 'isPartOf,image')

            assert_response :success
            assert_equal(@container.id, response.parsed_body.dig('@graph', 0, 'isPartOf', '@id'))
          end
        end
      end
    end
  end
end
