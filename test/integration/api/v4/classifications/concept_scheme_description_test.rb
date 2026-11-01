# frozen_string_literal: true

require 'v4/base'

module DataCycleCore
  module Api
    module V4
      module Classifications
        # #52307: a tree's description as dct:description, in the languages of the request like a concept's.
        class ConceptSchemeDescriptionTest < DataCycleCore::V4::Base
          setup do
            @scheme = DataCycleCore::ConceptScheme.create!(
              name: 'Described Tree',
              visibility: ['api'],
              description_i18n: { 'de' => 'Deutsche Beschreibung', 'en' => 'English description' }
            )
          end

          test 'show delivers the description in the requested language' do
            post api_v4_concept_scheme_path(id: @scheme.id, language: 'en')

            assert_equal 'English description', response.parsed_body.dig('@graph', 0, 'dct:description')
          end

          # A single language comes without a language tag, so a description in another language would
          # pass for the requested one.
          test 'show leaves the description out for a single language it is not maintained in' do
            @scheme.update!(description_i18n: { 'de' => 'Deutsche Beschreibung' })

            post api_v4_concept_scheme_path(id: @scheme.id, language: 'en')

            assert_not response.parsed_body.dig('@graph', 0).key?('dct:description')
          end

          test 'show tags the description with its language for several languages' do
            post api_v4_concept_scheme_path(id: @scheme.id, language: 'en,de')

            assert_equal(
              [{ '@language' => 'en', '@value' => 'English description' }, { '@language' => 'de', '@value' => 'Deutsche Beschreibung' }],
              response.parsed_body.dig('@graph', 0, 'dct:description')
            )
          end

          test 'index carries the description of a described tree only' do
            post api_v4_concept_schemes_path(page: { size: 100 })

            graph = response.parsed_body['@graph']

            assert_equal 'Deutsche Beschreibung', graph.find { |scheme| scheme['@id'] == @scheme.id }&.dig('dct:description')
            assert_not graph.find { |scheme| scheme['skos:prefLabel'] == 'Tags' }.key?('dct:description')
          end

          test 'a deleted tree keeps its description' do
            @scheme.destroy

            post api_v4_concept_schemes_path(filter: { attribute: { 'dct:deleted': { in: { min: 1.hour.ago.to_fs(:iso8601) } } } })

            assert_equal 'Deutsche Beschreibung', response.parsed_body['@graph'].find { |scheme| scheme['@id'] == @scheme.id }&.dig('dct:description')
          end

          test 'the OpenAPI document describes dct:description on a tree' do
            shared_components = DataCycleCore::OpenApi::Schemas::SharedComponents

            I18n.with_locale(:en) do
              assert_equal shared_components.translatable_value, shared_components.concept_scheme.dig('properties', 'dct:description')
            end
          end
        end
      end
    end
  end
end
