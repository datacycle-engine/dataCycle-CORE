# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Generic
    module Common
      module Extensions
        # Covers the import_concept_schemes / import_concepts orchestration methods
        # (included into ImportFunctions); the sibling Common::ImportConcepts data
        # helpers are covered by test/models/generic/common/import_concepts_test.rb.
        class ImportConceptsTest < DataCycleCore::TestCases::ActiveSupportTestCase
          before(:all) do
            @subject = DataCycleCore::Generic::Common::ImportFunctions
            @local_system = DataCycleCore::ExternalSystem.find_by(identifier: 'local-system')
          end

          # iterator must keep an explicit filter_object: keyword — filter_object? introspects for it
          def scheme_iterator
            ->(filter_object:) { [raw_item({ 'id' => '1', 'name' => 'CS' })] } # rubocop:disable Lint/UnusedBlockArgument
          end

          def concept_iterator
            ->(filter_object:) { [raw_item({ 'id' => '1' })] } # rubocop:disable Lint/UnusedBlockArgument
          end

          test 'import_concept_schemes upserts the processed concept scheme data' do
            data_processor = ->(**) { { name: 'CS One', external_key: 'cs-1', external_source_id: @local_system.id } }
            external_system_processor = ->(data_array:, **) { data_array }
            captured = nil

            DataCycleCore::ConceptScheme.stub(:upsert_all, lambda { |data, **_opts|
              captured = data
              [{ 'id' => 'csl-1' }]
            }) do
              assert(@subject.import_concept_schemes(utility_object: import_object('ics_step'), iterator: scheme_iterator, data_processor:, external_system_processor:, options: { import: {} }))
            end

            assert_equal([{ name: 'CS One', external_key: 'cs-1', external_source_id: @local_system.id }], captured)
          end

          # Redmine #52971: a run against a keyless scheme of the name keys it instead of adding a copy
          test 'import_concept_schemes keys an existing keyless scheme instead of inserting a copy, run after run' do
            keyless = keyless_concept_scheme('ICS Keyless', external_system_id: @local_system.id)

            2.times { import_concept_schemes_of({ 'name' => 'ICS Keyless' }) }

            assert_equal([keyless.id], DataCycleCore::ConceptScheme.where(name: 'ICS Keyless').ids)
            assert_equal('ICS Keyless', keyless.reload.external_key)
          end

          # Redmine #53007. Both tests backdate the timestamps: CURRENT_TIMESTAMP is the start of the test
          # transaction, so a scheme touched within it shows the time it was created at.
          test 'import_concept_schemes leaves an unchanged scheme as it is' do
            import_concept_schemes_of({ 'id' => 'ics-unchanged', 'name' => 'ICS Unchanged' })
            scheme = DataCycleCore::ConceptScheme.find_by!(external_system_id: @local_system.id, external_key: 'ics-unchanged')
            scheme.update_columns(created_at: backdated, updated_at: backdated, visibility: ['api'])

            import_concept_schemes_of({ 'id' => 'ics-unchanged', 'name' => 'ICS Unchanged' })

            assert_equal([backdated, backdated, ['api']], scheme.reload.attributes.values_at('created_at', 'updated_at', 'visibility'))
          end

          test 'import_concept_schemes renames a scheme by its key, keeping created_at and visibility' do
            scheme = DataCycleCore::ConceptScheme.create!(name: 'ICS Old Name', external_system_id: @local_system.id, external_key: 'ics-renamed', visibility: ['api'])
            scheme.update_columns(created_at: backdated, updated_at: backdated)

            import_concept_schemes_of({ 'id' => 'ics-renamed', 'name' => 'ICS New Name' })

            assert_equal(['ICS New Name', backdated, ['api']], scheme.reload.attributes.values_at('name', 'created_at', 'visibility'))
            assert_operator(scheme.updated_at, :>, backdated)
          end

          test 'import_concept_schemes fails the phase when processing raises' do
            data_processor = ->(**) { raise 'boom' }
            external_system_processor = ->(**) { [] }

            stub_instrument do
              result = assert_nothing_raised do
                @subject.import_concept_schemes(utility_object: import_object('icse_step'), iterator: scheme_iterator, data_processor:, external_system_processor:, options: { import: {} })
              end

              assert_not(result)
            end
          end

          test 'import_concepts upserts classifications, mappings and geoms per scheme' do
            scheme = concept_scheme_double
            data_processor = ->(**) { { external_key: 'c1', name: 'C One' } }
            data_transformer = ->(**) { { scheme => [{ external_key: 'c1', name: 'C One' }] } }
            data_mapping_processor = ->(**) { [{ parent_id: 'p', child_id: 'c', link_type: 'related' }] }
            data_geom_processor = ->(**) { [{ concept_id: 'a', geom: 'POINT (1 2)' }] }
            captured_mappings = nil

            DataCycleCore::ConceptLink.stub(:insert_all, lambda { |mappings, **_opts|
              captured_mappings = mappings
              [{ 'id' => 'link-1' }]
            }) do
              DataCycleCore::ConceptPolygon.stub(:upsert_all_geoms, 1) do
                result = @subject.import_concepts(utility_object: import_object('ic_step'), iterator: concept_iterator, data_processor:, data_transformer:, data_mapping_processor:, data_geom_processor:, options: { import: {} })

                assert(result)
              end
            end

            assert_equal([{ parent_id: 'p', child_id: 'c', link_type: 'related' }], captured_mappings)
          end

          test 'import_concepts logs an error for a missing concept scheme' do
            data_processor = ->(**) { { external_key: 'c1', name: 'C One' } }
            data_transformer = ->(**) { { nil => [{ external_key: 'c1' }] } }
            data_mapping_processor = ->(**) { [] }
            data_geom_processor = ->(**) { [] }

            stub_instrument do
              DataCycleCore::ConceptLink.stub(:insert_all, []) do
                DataCycleCore::ConceptPolygon.stub(:upsert_all_geoms, 0) do
                  assert_nothing_raised do
                    @subject.import_concepts(utility_object: import_object('icn_step'), iterator: concept_iterator, data_processor:, data_transformer:, data_mapping_processor:, data_geom_processor:, options: { import: {} })
                  end
                end
              end
            end
          end

          test 'import_concepts re-raises per-scheme errors and fails the phase in local environments' do
            scheme = failing_concept_scheme_double
            data_processor = ->(**) { { external_key: 'c1' } }
            data_transformer = ->(**) { { scheme => [{ external_key: 'c1' }] } }
            data_mapping_processor = ->(**) { [] }
            data_geom_processor = ->(**) { [] }

            stub_instrument do
              result = assert_nothing_raised do
                @subject.import_concepts(utility_object: import_object('ice_step'), iterator: concept_iterator, data_processor:, data_transformer:, data_mapping_processor:, data_geom_processor:, options: { import: {} })
              end

              assert_not(result)
            end
          end

          test 'import_concepts swallows per-scheme errors outside local environments' do
            scheme = failing_concept_scheme_double
            data_processor = ->(**) { { external_key: 'c1' } }
            data_transformer = ->(**) { { scheme => [{ external_key: 'c1' }] } }
            data_mapping_processor = ->(**) { [] }
            data_geom_processor = ->(**) { [] }

            stub_instrument do
              Rails.env.stub(:local?, false) do
                DataCycleCore::ConceptLink.stub(:insert_all, []) do
                  DataCycleCore::ConceptPolygon.stub(:upsert_all_geoms, 0) do
                    assert_nothing_raised do
                      @subject.import_concepts(utility_object: import_object('icx_step'), iterator: concept_iterator, data_processor:, data_transformer:, data_mapping_processor:, data_geom_processor:, options: { import: {} })
                    end
                  end
                end
              end
            end
          end

          private

          def import_object(name)
            DataCycleCore::Generic::ImportObject.new(
              external_source: @local_system,
              locales: [:de],
              import: { import_strategy: 'DataCycleCore::Generic::Common::ImportContents', source_type: 'things', name: }
            )
          end

          # one run of the ImportConceptSchemes strategy over +items+, the raw data of one scheme each
          def import_concept_schemes_of(*items)
            strategy = DataCycleCore::Generic::Common::ImportConceptSchemes
            iterator = ->(filter_object:) { items.map { |item| raw_item(item) } } # rubocop:disable Lint/UnusedBlockArgument

            assert(@subject.import_concept_schemes(
                     utility_object: import_object('ics_strategy_step'), iterator:, options: { import: { locales: ['de'] } },
                     data_processor: strategy.method(:process_content).to_proc, external_system_processor: strategy.method(:external_system_identifiers_to_ids).to_proc
                   ))
          end

          def backdated
            Time.zone.local(2026, 1, 1, 12)
          end

          def raw_item(data)
            Class.new {
              def initialize(dump) = (@dump = dump)
              attr_reader :dump
            }.new({ de: data })
          end

          def concept_scheme_double
            Class.new {
              def name = 'Scheme One'
              def external_key = 'scheme-1'
              def upsert_all_external_concepts(_concepts) = [{ 'id' => 'cls-1' }]
            }.new
          end

          def failing_concept_scheme_double
            Class.new {
              def name = 'Boom Scheme'
              def external_key = 'boom'
              def upsert_all_external_concepts(_concepts) = raise('boom')
            }.new
          end

          def stub_instrument(&)
            ActiveSupport::Notifications.stub(:instrument, ->(*_args, **_kwargs, &block) { block&.call }, &)
          end
        end
      end
    end
  end
end
