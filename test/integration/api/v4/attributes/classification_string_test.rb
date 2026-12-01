# frozen_string_literal: true

require 'v4/base'

module DataCycleCore
  module Api
    module V4
      module Attributes
        # [#53515] api partial string names a concept by Concept#api_value, as partial array does.
        class ClassificationStringTest < DataCycleCore::V4::Base
          before(:all) do
            concepts = DataCycleCore::Concept.for_tree('Rezeptkategorien').index_by(&:internal_name)
            concepts['Gebäck'].update_column(:uri, '')
            concepts['Mehlspeise'].update_column(:uri, 'https://example.org/mehlspeise')

            @blank_uri = DataCycleCore::TestPreparations.create_content(template_name: 'Rezept', data_hash: { name: 'Rezept mit leerer URI', recipe_category: [concepts['Gebäck'].id] })
            @uri = DataCycleCore::TestPreparations.create_content(template_name: 'Rezept', data_hash: { name: 'Rezept mit URI', recipe_category: [concepts['Mehlspeise'].id] })
          end

          test 'a concept with a blank uri delivers its name' do
            post api_v4_thing_path(id: @blank_uri.id)

            assert_equal 'Gebäck', response.parsed_body.dig('@graph', 0, 'recipeCategory')
          end

          test 'a concept with a uri delivers the uri' do
            post api_v4_thing_path(id: @uri.id)

            assert_equal 'https://example.org/mehlspeise', response.parsed_body.dig('@graph', 0, 'recipeCategory')
          end
        end
      end
    end
  end
end
