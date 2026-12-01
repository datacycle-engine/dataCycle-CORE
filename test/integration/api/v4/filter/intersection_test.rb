# frozen_string_literal: true

require 'v4/base'

module DataCycleCore
  module Api
    module V4
      module Filter
        class IntersectionTest < DataCycleCore::V4::Base
          before(:all) do
            DataCycleCore::Thing.delete_all

            @cc0 = DataCycleCore::Concept.for_tree('Lizenzen').with_name('CC0').first
            @cc_by = DataCycleCore::Concept.for_tree('Lizenzen').with_name('CC BY').first
            @poi_data_type = DataCycleCore::Concept.for_tree('Inhaltstypen').with_name('POI').first

            image_cc0 = create_test_image(@cc0)
            image_cc_by = create_test_image(@cc_by)

            @poi_both = create_test_poi([image_cc0.id, image_cc_by.id])
            @poi_cc0 = create_test_poi([image_cc0.id])
            @poi_cc_by = create_test_poi([image_cc_by.id])

            @event = create_test_event(@poi_both)
            create_test_event(@poi_cc0)

            @thing_count = DataCycleCore::Thing.where.not(content_type: 'embedded').count
          end

          def create_test_image(license_classification)
            image = DataCycleCore::V4::DummyDataHelper.create_data('image')
            image.set_data_hash(partial_update: true, prevent_history: true, data_hash: { license_classification: [license_classification.id] })

            image
          end

          def create_test_poi(image_ids)
            poi = DataCycleCore::V4::DummyDataHelper.create_data('minimal_poi')
            poi.set_data_hash(partial_update: true, prevent_history: true, data_hash: { image: image_ids })

            poi
          end

          def create_test_event(location)
            event = DataCycleCore::V4::DummyDataHelper.create_data('minimal_event')
            event.set_data_hash(partial_update: true, prevent_history: true, data_hash: { content_location: [location.id] })

            event
          end

          def image_licensed(concept)
            { graph: { image: { classifications: { in: { withSubtree: [concept.id] } } } } }
          end

          def pois
            { classifications: { in: { withSubtree: [@poi_data_type.id] } } }
          end

          def assert_found(expected, filter)
            post api_v4_things_path, params: { filter: }, as: :json

            assert_response :success
            assert_equal(expected.pluck(:id).sort, response.parsed_body['@graph'].pluck('@id').sort)
          end

          test 'api/v4/things parameter intersection matches each graph filter on its own related content' do
            assert_found([@poi_both], pois.merge(intersection: [image_licensed(@cc0), image_licensed(@cc_by)]))

            # both licences in one graph filter have to be carried by one and the same image
            assert_found([], pois.merge(graph: { image: { classifications: { in: { withSubtree: [@cc0.id, @cc_by.id] } } } }))
          end

          test 'api/v4/things parameter intersection nested in union' do
            filter = pois.merge(
              union: [
                { intersection: [image_licensed(@cc0), image_licensed(@cc_by)] },
                { contentId: { in: [@poi_cc_by.id] } }
              ]
            )

            assert_found([@poi_both, @poi_cc_by], filter)
          end

          test 'api/v4/things parameter intersection nested in graph' do
            filter = { graph: { content_location: { intersection: [image_licensed(@cc0), image_licensed(@cc_by)] } } }

            assert_found([@event], filter)
          end

          test 'api/v4/things parameter intersection without elements does not restrict' do
            post api_v4_things_path, params: { filter: { intersection: [] } }, as: :json

            assert_api_count_result(@thing_count)
          end
        end
      end
    end
  end
end
