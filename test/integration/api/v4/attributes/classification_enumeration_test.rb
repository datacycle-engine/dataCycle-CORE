# frozen_string_literal: true

require 'v4/base'

module DataCycleCore
  module Api
    module V4
      module Attributes
        # [#53515] api partial enumeration names a concept by Concept#api_value, as partial string does.
        class ClassificationEnumerationTest < DataCycleCore::V4::Base
          before(:all) do
            concepts = DataCycleCore::Concept.for_tree('Geschlecht').index_by(&:internal_name)
            concepts['Männlich'].update_column(:uri, '')

            @blank_uri = DataCycleCore::TestPreparations.create_content(template_name: 'Person', data_hash: { given_name: 'Ohne', family_name: 'URI', gender: [concepts['Männlich'].id] })
            @uri = DataCycleCore::TestPreparations.create_content(template_name: 'Person', data_hash: { given_name: 'Mit', family_name: 'URI', gender: [concepts['Weiblich'].id] })
          end

          test 'a concept with a blank uri delivers its name' do
            post api_v4_thing_path(id: @blank_uri.id)

            assert_equal [{ '@type' => 'GenderType', 'name' => 'Männlich' }], response.parsed_body.dig('@graph', 0, 'gender')
          end

          test 'a concept with a uri delivers the uri' do
            post api_v4_thing_path(id: @uri.id)

            assert_equal [{ '@type' => 'GenderType', 'name' => 'https://schema.org/Female' }], response.parsed_body.dig('@graph', 0, 'gender')
          end
        end
      end
    end
  end
end
