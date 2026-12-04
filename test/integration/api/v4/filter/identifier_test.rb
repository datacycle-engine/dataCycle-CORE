# frozen_string_literal: true

require 'v4/base'

module DataCycleCore
  module Api
    module V4
      module Filter
        class IdentifierTest < DataCycleCore::V4::Base
          before(:all) do
            remote = DataCycleCore::ExternalSystem.find_by(identifier: 'remote-system')
            remote_two = DataCycleCore::ExternalSystem.find_by(identifier: 'remote-system-2')

            @imported = create_article('imported', remote, '4711')
            @imported.add_external_system_data(remote_two, nil, 'success', 'export', 'shared')

            @imported_elsewhere = create_article('imported elsewhere', remote_two, '4711')

            @imported_without_key = create_article('imported without key', DataCycleCore::ExternalSystem.find_by(identifier: 'remote-system-3'))

            @merged = create_article('merged')
            @merged.add_external_system_data(remote, nil, 'success', 'duplicate', 'dup-1')
            @merged.add_external_system_data(remote_two, nil, 'success', 'export', nil)

            create_article('local')
          end

          test 'value and propertyID have to match the same identifier entry' do
            assert_identifier_filter([@imported], value: { in: { equals: '4711' } }, propertyID: { in: { equals: 'remote-system' } })
            assert_identifier_filter([], value: { in: { equals: 'shared' } }, propertyID: { in: { equals: 'remote-system' } })
            assert_identifier_filter([@imported], value: { in: { equals: 'shared' } }, propertyID: { in: { equals: 'remote-system-2' } })
          end

          test 'primary sources and keyed syncs are matched alike' do
            assert_identifier_filter([@imported, @imported_elsewhere], value: { in: { equals: '4711' } })
            assert_identifier_filter([@merged], value: { in: { equals: 'dup-1' } })
            # the export sync of @merged to remote-system-2 carries no key
            assert_identifier_filter([@imported, @imported_elsewhere], propertyID: { in: { equals: 'remote-system-2' } })
          end

          # the API renders the primary source without a key as well, with a null value
          test 'a primary source without a key is matched by its system' do
            assert_identifier_filter([@imported_without_key], propertyID: { in: { equals: 'remote-system-3' } })
            assert_identifier_filter([@imported_without_key], propertyID: { in: { equals: 'remote-system-3' } }, primary: true)
          end

          test 'equals and like take comma-separated alternatives' do
            assert_identifier_filter([@imported, @merged], value: { in: { equals: '4711, dup-1' } }, propertyID: { in: { equals: 'remote-system' } })
            assert_identifier_filter([@imported, @merged], value: { in: { like: 'dup,shar' } })
            assert_identifier_filter([@imported, @imported_elsewhere], propertyID: { in: { like: 'REMOTE-SYSTEM-2' } })
          end

          test 'primary keeps to the primary source, false to the syncs' do
            assert_identifier_filter([@imported, @imported_elsewhere], value: { in: { like: '47' } }, primary: true)
            assert_identifier_filter([], value: { in: { equals: 'shared' } }, primary: true)
            assert_identifier_filter([@merged], propertyID: { in: { equals: 'remote-system' } }, primary: false)
            assert_identifier_filter([@merged], propertyID: { in: { equals: 'remote-system' } }, primary: 'no')
          end

          test 'a JSON body may carry the value as a number' do
            post api_v4_things_path,
                 params: { filter: { identifier: { value: { in: { equals: 4711 } }, propertyID: { in: { equals: 'remote-system' } } } } },
                 as: :json

            assert_response(:success)
            assert_equal([@imported.id], response.parsed_body['@graph'].pluck('@id'))
          end

          test 'notIn is rejected' do
            post api_v4_things_path(filter: { identifier: { value: { notIn: { equals: '4711' } } } })

            assert_response(:bad_request)
            assert_equal(
              {
                'source' => { 'parameter' => 'filter[identifier][value][notIn][equals]' },
                'title' => 'Invalid Query Parameter',
                'detail' => 'is not allowed'
              },
              response.parsed_body.dig('errors', 0)
            )
          end

          private

          def create_article(name, external_source = nil, external_key = nil)
            content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { 'name' => name })
            content.update!(external_source_id: external_source&.id, external_key:)
            content
          end

          def assert_identifier_filter(expected, **identifier)
            post api_v4_things_path(filter: { identifier: })

            assert_response(:success)
            assert_equal(expected.map(&:id).sort, response.parsed_body['@graph'].pluck('@id').sort)
          end
        end
      end
    end
  end
end
