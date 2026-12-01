# frozen_string_literal: true

require 'v4/base'

module DataCycleCore
  module Api
    module V4
      module Filter
        class UnionTest < DataCycleCore::V4::Base
          before(:all) do
            DataCycleCore::Thing.delete_all

            # name: Headline used for event, event_series and poi
            @event = DataCycleCore::V4::DummyDataHelper.create_data('minimal_event')
            image = DataCycleCore::V4::DummyDataHelper.create_data('image')
            @event_poi = DataCycleCore::V4::DummyDataHelper.create_data('poi')
            lat_long = {
              latitude: 3,
              longitude: 3,
              location: RGeo::Geographic.spherical_factory(srid: 4326).point(3.to_f, 3.to_f)
            }
            @event_poi.set_data_hash(partial_update: true, prevent_history: true, data_hash: lat_long)

            @event.set_data_hash(partial_update: true, prevent_history: true, data_hash:
              {
                image: [image.id],
                content_location: [@event_poi.id]
              })

            @poi = DataCycleCore::V4::DummyDataHelper.create_data('poi')
            lat_long = {
              latitude: 5,
              longitude: 5,
              location: RGeo::Geographic.spherical_factory(srid: 4326).point(5.to_f, 5.to_f)
            }
            @poi.set_data_hash(partial_update: true, prevent_history: true, data_hash: lat_long)

            @poi2 = DataCycleCore::V4::DummyDataHelper.create_data('poi')
            lat_long = {
              latitude: 20,
              longitude: 20,
              location: RGeo::Geographic.spherical_factory(srid: 4326).point(20.to_f, 20.to_f)
            }
            @poi2.set_data_hash(partial_update: true, prevent_history: true, data_hash: lat_long)

            @person = DataCycleCore::V4::DummyDataHelper.create_data('minimal_person')

            @stored_filter = DataCycleCore::StoredFilter.create(
              name: 'filtered_event_poi',
              user_id: DataCycleCore::User.find_by(email: 'tester@datacycle.at').id,
              language: ['de'],
              parameters: [{
                'c' => 'd',
                'm' => 'i',
                'n' => 'Inhaltstypen',
                't' => 'concept_ids',
                'v' => [DataCycleCore::Concept.find_by(name: 'Person').id, DataCycleCore::Concept.find_by(name: 'POI').id, DataCycleCore::Concept.find_by(name: 'Veranstaltung').id]
              }],
              api: true
            )

            @stored_filter_poi = DataCycleCore::StoredFilter.create(
              name: 'filtered_poi',
              user_id: DataCycleCore::User.find_by(email: 'tester@datacycle.at').id,
              language: ['de'],
              parameters: [{
                'c' => 'd',
                'm' => 'i',
                'n' => 'Inhaltstypen',
                't' => 'concept_ids',
                'v' => [DataCycleCore::Concept.find_by(name: 'POI').id]
              }],
              api: true
            )

            @stored_filter_place = DataCycleCore::StoredFilter.create(
              name: 'filtered_place',
              user_id: DataCycleCore::User.find_by(email: 'tester@datacycle.at').id,
              language: ['de'],
              parameters: [{
                'c' => 'd',
                'm' => 'i',
                'n' => 'Inhaltstypen',
                't' => 'concept_ids',
                'v' => [DataCycleCore::Concept.find_by(name: 'Ort').id]
              }],
              api: true
            )

            @stored_filter_event = DataCycleCore::StoredFilter.create(
              name: 'filtered_event',
              user_id: DataCycleCore::User.find_by(email: 'tester@datacycle.at').id,
              language: ['de'],
              parameters: [{
                'c' => 'd',
                'm' => 'i',
                'n' => 'Inhaltstypen',
                't' => 'concept_ids',
                'v' => [DataCycleCore::Concept.find_by(name: 'Veranstaltung').id]
              }],
              api: true
            )

            @stored_filter_event_person = DataCycleCore::StoredFilter.create(
              name: 'filtered_event_person',
              user_id: DataCycleCore::User.find_by(email: 'tester@datacycle.at').id,
              language: ['de'],
              parameters: [{
                'c' => 'd',
                'm' => 'i',
                'n' => 'Inhaltstypen',
                't' => 'concept_ids',
                'v' => [DataCycleCore::Concept.find_by(name: 'Person').id, DataCycleCore::Concept.find_by(name: 'Veranstaltung').id]
              }],
              api: true
            )

            @stored_filter_person = DataCycleCore::StoredFilter.create(
              name: 'filtered_person',
              user_id: DataCycleCore::User.find_by(email: 'tester@datacycle.at').id,
              language: ['de'],
              parameters: [{
                'c' => 'd',
                'm' => 'i',
                'n' => 'Inhaltstypen',
                't' => 'concept_ids',
                'v' => [DataCycleCore::Concept.find_by(name: 'Person').id]
              }],
              api: true
            )

            @watch_list_event_poi1 = DataCycleCore::TestPreparations.create_watch_list(name: 'TestWatchList1')
            DataCycleCore::WatchListDataHash.find_or_create_by(watch_list_id: @watch_list_event_poi1.id, thing_id: @event.id)
            DataCycleCore::WatchListDataHash.find_or_create_by(watch_list_id: @watch_list_event_poi1.id, thing_id: @poi.id)

            @watch_list_poi2 = DataCycleCore::TestPreparations.create_watch_list(name: 'TestWatchList2')
            DataCycleCore::WatchListDataHash.find_or_create_by(watch_list_id: @watch_list_poi2.id, thing_id: @poi2.id)

            @watch_list_person_poi_poi2 = DataCycleCore::TestPreparations.create_watch_list(name: 'TestWatchList3')
            DataCycleCore::WatchListDataHash.find_or_create_by(watch_list_id: @watch_list_person_poi_poi2.id, thing_id: @person.id)
            DataCycleCore::WatchListDataHash.find_or_create_by(watch_list_id: @watch_list_person_poi_poi2.id, thing_id: @poi.id)
            DataCycleCore::WatchListDataHash.find_or_create_by(watch_list_id: @watch_list_person_poi_poi2.id, thing_id: @poi2.id)

            @watch_list_event_poi = DataCycleCore::TestPreparations.create_watch_list(name: 'TestWatchList4')
            DataCycleCore::WatchListDataHash.find_or_create_by(watch_list_id: @watch_list_event_poi.id, thing_id: @event_poi.id)

            # 4 Images
            # 3 POI's
            # 1 Event
            # 1 Person
            @thing_count = DataCycleCore::Thing.where.not(content_type: 'embedded').count
          end

          test 'api/v4/endpoints make sure contentId,filterId and watch_list id are also available on filter root and linked' do
            params = {}
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(5)
            assert_equal([@event.id, @poi.id, @poi2.id, @event_poi.id, @person.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                contentId: {
                  in: [
                    @event.id
                  ]
                }
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(1)
            assert_equal(@event.id, json_data['@graph'].first['@id'])

            params = {
              filter: {
                linked: {
                  content_location: {
                    contentId: {
                      in: [
                        @event_poi.id
                      ]
                    }
                  }
                }
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(1)
            assert_equal(@event.id, json_data['@graph'].first['@id'])

            params = {
              filter: {
                filterId: {
                  in: [
                    @stored_filter_event.id
                  ]
                }
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(1)
            assert_equal(@event.id, json_data['@graph'].first['@id'])

            params = {
              filter: {
                linked: {
                  content_location: {
                    filterId: {
                      in: [
                        @stored_filter_place.id
                      ]
                    }
                  }
                }
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(1)
            assert_equal(@event.id, json_data['@graph'].first['@id'])

            params = {
              filter: {
                watchListId: {
                  in: [
                    @watch_list_event_poi1.id
                  ]
                }
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(2)
            assert_equal([@event.id, @poi.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                linked: {
                  content_location: {
                    watchListId: {
                      in: [
                        @watch_list_event_poi.id
                      ]
                    }
                  }
                }
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(1)
            assert_equal([@event.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                endpointId: {
                  in: [
                    @watch_list_event_poi1.id
                  ]
                }
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(2)
            assert_equal([@event.id, @poi.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                linked: {
                  content_location: {
                    endpointId: {
                      in: [
                        @watch_list_event_poi.id
                      ]
                    }
                  }
                }
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(1)
            assert_equal([@event.id].sort, json_data['@graph'].pluck('@id').sort)
          end

          test 'api/v4/endpoints parameter union with contentId' do
            params = {}
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(5)
            assert_equal([@event.id, @poi.id, @poi2.id, @event_poi.id, @person.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                union: [
                  {
                    contentId: {
                      in: [
                        @event.id
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(1)
            assert_equal(@event.id, json_data['@graph'].first['@id'])

            params = {
              filter: {
                union: [
                  {
                    contentId: {
                      in: [
                        "#{@event.id},#{@poi.id}"
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(2)
            assert_equal([@event.id, @poi.id].sort, json_data['@graph'].pluck('@id').sort)

            # You must not find linked items
            params = {
              filter: {
                union: [
                  {
                    contentId: {
                      in: [
                        @poi.image.first.id.to_s
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json

            assert_api_count_result(0)

            # You must not find items by using AND
            params = {
              filter: {
                union: [
                  {
                    contentId: {
                      in: [
                        @event.id,
                        @poi.id
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json

            assert_api_count_result(0)

            params = {
              filter: {
                union: [
                  {
                    contentId: {
                      notIn: [
                        @event.id
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(4)
            assert_equal([@event_poi.id, @poi.id, @poi2.id, @person.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                union: [
                  {
                    contentId: {
                      notIn: [
                        "#{@event.id},#{@poi.id}"
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(3)
            assert_equal([@event_poi.id, @poi2.id, @person.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                union: [
                  {
                    contentId: {
                      notIn: [
                        @event.id,
                        @poi.id
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json

            assert_api_count_result(3)
            assert_equal([@event_poi.id, @poi2.id, @person.id].sort, json_data['@graph'].pluck('@id').sort)

            # OR filters
            params = {
              filter: {
                union: [
                  {
                    contentId: {
                      in: [
                        @event.id
                      ]
                    }
                  },
                  {
                    contentId: {
                      in: [
                        @poi.id
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            # post api_v4_stored_filter_path(params), as: :json
            json_data = response.parsed_body

            assert_api_count_result(2)
            assert_equal([@event.id, @poi.id].sort, json_data['@graph'].pluck('@id').sort)
          end

          test 'api/v4/endpoints parameter union with filterId' do
            params = {}
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_equal([@event.id, @poi.id, @poi2.id, @event_poi.id, @person.id].sort, json_data['@graph'].pluck('@id').sort)
            assert_api_count_result(5)

            params = {
              filter: {
                union: [
                  {
                    filterId: {
                      in: [
                        @stored_filter_event.id
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(1)
            assert_equal(@event.id, json_data['@graph'].first['@id'])

            params = {
              filter: {
                union: [
                  {
                    filterId: {
                      in: [
                        @stored_filter_poi.id
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(3)
            assert_equal([@poi.id, @poi2.id, @event_poi.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                union: [
                  {
                    filterId: {
                      in: [
                        "#{@stored_filter_poi.id},#{@stored_filter_event.id}"
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(4)
            assert_equal([@event.id, @poi.id, @poi2.id, @event_poi.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                union: [
                  {
                    filterId: {
                      in: [
                        @stored_filter_poi.id,
                        @stored_filter_event.id
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json

            assert_api_count_result(0)

            params = {
              filter: {
                union: [
                  {
                    filterId: {
                      in: [
                        @stored_filter_event.id,
                        @stored_filter_event_person.id
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(1)
            assert_equal([@event.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                union: [
                  {
                    filterId: {
                      notIn: [
                        @stored_filter_place.id
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(2)
            assert_equal([@event.id, @person.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                union: [
                  {
                    filterId: {
                      notIn: [
                        "#{@stored_filter_event.id},#{@stored_filter_person.id}"
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(3)
            assert_equal([@poi.id, @poi2.id, @event_poi.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                union: [
                  {
                    filterId: {
                      notIn: [
                        @stored_filter_event.id,
                        @stored_filter_person.id
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(3)
            assert_equal([@poi.id, @poi2.id, @event_poi.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                union: [
                  {
                    filterId: {
                      in: [
                        @stored_filter_event.id
                      ]
                    }
                  },
                  {
                    filterId: {
                      in: [
                        @stored_filter_poi.id
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(4)
            assert_equal([@poi.id, @poi2.id, @event_poi.id, @event.id].sort, json_data['@graph'].pluck('@id').sort)
          end

          test 'api/v4/endpoints parameter union with watchListId' do
            params = {}
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_equal([@event.id, @poi.id, @poi2.id, @event_poi.id, @person.id].sort, json_data['@graph'].pluck('@id').sort)
            assert_api_count_result(5)

            params = {
              filter: {
                union: [
                  {
                    watchListId: {
                      in: [
                        @watch_list_event_poi1.id
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(2)
            assert_equal([@event.id, @poi.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                union: [
                  {
                    watchListId: {
                      in: [
                        @watch_list_person_poi_poi2.id
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(3)
            assert_equal([@person.id, @poi.id, @poi2.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                union: [
                  {
                    watchListId: {
                      in: [
                        "#{@watch_list_event_poi1.id},#{@watch_list_person_poi_poi2.id}"
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(4)
            assert_equal([@event.id, @person.id, @poi.id, @poi2.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                union: [
                  {
                    watchListId: {
                      in: [
                        @watch_list_event_poi1.id,
                        @watch_list_person_poi_poi2.id
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(1)
            assert_equal([@poi.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                union: [
                  {
                    watchListId: {
                      notIn: [
                        @watch_list_person_poi_poi2.id
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(2)
            assert_equal([@event.id, @event_poi.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                union: [
                  {
                    watchListId: {
                      notIn: [
                        "#{@watch_list_event_poi1.id},#{@watch_list_poi2.id}"
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(2)
            assert_equal([@event_poi.id, @person.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                union: [
                  {
                    watchListId: {
                      notIn: [
                        @watch_list_event_poi1.id,
                        @watch_list_poi2.id
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(2)
            assert_equal([@event_poi.id, @person.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                union: [
                  {
                    watchListId: {
                      in: [
                        @watch_list_event_poi1.id
                      ]
                    }
                  },
                  {
                    watchListId: {
                      in: [
                        @watch_list_poi2.id
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(3)
            assert_equal([@event.id, @poi.id, @poi2.id].sort, json_data['@graph'].pluck('@id').sort)
          end

          test 'api/v4/endpoints parameter union edge cases' do
            params = {
              filter: {
                union: [
                  {
                    filterId: {
                      in: []
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json

            assert_response :bad_request

            params = {
              filter: {
                union: [
                  {
                    watchListId: {
                      in: []
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json

            assert_response :bad_request

            params = {
              filter: {
                union: [
                  {
                    watchListId: {
                      in: [SecureRandom.uuid]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json

            assert_api_count_result(0)
          end

          test 'api/v4/endpoints parameter combine id filters' do
            params = {
              filter: {
                union: [
                  {
                    contentId: {
                      in: [
                        @person.id
                      ]
                    }
                  },
                  {
                    filterId: {
                      in: [
                        @stored_filter_poi.id
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(4)
            assert_equal([@poi.id, @poi2.id, @event_poi.id, @person.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                union: [
                  {
                    contentId: {
                      in: [
                        @person.id
                      ]
                    }
                  },
                  {
                    watchListId: {
                      in: [
                        @watch_list_event_poi1.id
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(3)
            assert_equal([@event.id, @poi.id, @person.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                union: [
                  {
                    watchListId: {
                      in: [
                        @watch_list_event_poi1.id
                      ]
                    }
                  },
                  {
                    filterId: {
                      in: [
                        @stored_filter_poi.id
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(4)
            assert_equal([@event.id, @poi.id, @poi2.id, @event_poi.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                union: [
                  {
                    contentId: {
                      in: [
                        @person.id
                      ]
                    }
                  },
                  {
                    watchListId: {
                      in: [
                        @watch_list_event_poi1.id
                      ]
                    }
                  },
                  {
                    filterId: {
                      in: [
                        @stored_filter_poi.id
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(5)
            assert_equal([@event.id, @poi.id, @poi2.id, @event_poi.id, @person.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                union: [
                  {
                    endpointId: {
                      in: [
                        "#{@watch_list_event_poi1.id},#{@stored_filter_poi.id}"
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(4)
            assert_equal([@event.id, @poi.id, @poi2.id, @event_poi.id].sort, json_data['@graph'].pluck('@id').sort)

            params = {
              filter: {
                union: [
                  {
                    contentId: {
                      in: [
                        @person.id
                      ]
                    }
                  },
                  {
                    endpointId: {
                      in: [
                        "#{@watch_list_event_poi1.id},#{@stored_filter_poi.id}"
                      ]
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(5)
            assert_equal([@event.id, @poi.id, @poi2.id, @event_poi.id, @person.id].sort, json_data['@graph'].pluck('@id').sort)
          end

          test 'api/v4/endpoints parameter combine with more filters' do
            orig_ts = @event.updated_at
            @event.update_column(:updated_at, 10.days.ago)
            params = {
              filter: {
                union: [
                  {
                    contentId: {
                      in: [
                        @person.id
                      ]
                    }
                  },
                  {
                    filterId: {
                      in: [
                        @stored_filter_poi.id
                      ]
                    }
                  },
                  attribute: {
                    'dct:modified': {
                      in: {
                        max: 5.days.ago.to_fs(:iso8601)
                      }
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(5)
            assert_equal([@event.id, @poi.id, @poi2.id, @event_poi.id, @person.id].sort, json_data['@graph'].pluck('@id').sort)
            @event.update_column(:updated_at, orig_ts)

            orig_ts = @event.updated_at
            @event.update_column(:updated_at, 10.days.ago)
            params = {
              filter: {
                union: [
                  {
                    contentId: {
                      in: [
                        @person.id
                      ]
                    }
                  },
                  {
                    filterId: {
                      in: [
                        @stored_filter_poi.id
                      ]
                    },
                    attribute: {
                      'dct:modified': {
                        in: {
                          max: 5.days.ago.to_fs(:iso8601)
                        }
                      }
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(1)
            assert_equal([@person.id].sort, json_data['@graph'].pluck('@id').sort)
            @event.update_column(:updated_at, orig_ts)

            orig_ts = @poi.updated_at
            @poi.update_column(:updated_at, 10.days.ago)
            params = {
              filter: {
                union: [
                  {
                    contentId: {
                      in: [
                        @person.id
                      ]
                    }
                  },
                  {
                    filterId: {
                      in: [
                        @stored_filter_poi.id
                      ]
                    }
                  }
                ],
                attribute: {
                  'dct:modified': {
                    in: {
                      max: 5.days.ago.to_fs(:iso8601)
                    }
                  }
                }
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(1)
            assert_equal([@poi.id].sort, json_data['@graph'].pluck('@id').sort)
            @poi.update_column(:updated_at, orig_ts)

            params = {
              filter: {
                union: [
                  {
                    contentId: {
                      in: [
                        @person.id
                      ]
                    }
                  },
                  {
                    filterId: {
                      in: [
                        @stored_filter_poi.id
                      ]
                    }
                  }
                ],
                geo: {
                  in: {
                    box: ['1', '1', '10', '10']
                  }
                }
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(2)
            assert_equal([@event_poi.id, @poi.id].sort, json_data['@graph'].pluck('@id').sort)

            # distance: 1 degree ~ 111km
            distance_one_degree = 111 * 1000
            params = {
              filter: {
                union: [
                  {
                    contentId: {
                      in: [
                        @person.id
                      ]
                    }
                  },
                  {
                    filterId: {
                      in: [
                        @stored_filter_poi.id
                      ]
                    }
                  }
                ],
                geo: {
                  in: {
                    perimeter: ['1', '1', (7 * distance_one_degree)]
                  }
                }
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(2)
            assert_equal([@event_poi.id, @poi.id].sort, json_data['@graph'].pluck('@id').sort)

            # distance: 1 degree ~ 111km
            distance_one_degree = 111 * 1000
            params = {
              filter: {
                union: [
                  {
                    linked: {
                      content_location: {
                        geo: {
                          in: {
                            perimeter: ['1', '1', (7 * distance_one_degree)]
                          }
                        }
                      }
                    }
                  },
                  {
                    geo: {
                      in: {
                        perimeter: ['1', '1', (7 * distance_one_degree)]
                      }
                    }
                  }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json
            json_data = response.parsed_body

            assert_api_count_result(3)
            assert_equal([@event.id, @event_poi.id, @poi.id].sort, json_data['@graph'].pluck('@id').sort)
          end

          test 'api/v4/endpoints parameter union with watchListId and filterIds' do
            union_filter = DataCycleCore::StoredFilter.create(
              name: 'union_params',
              user_id: DataCycleCore::User.find_by(email: 'tester@datacycle.at').id,
              language: ['de'],
              parameters: [{
                'c' => 'a',
                'm' => 'i',
                't' => 'union',
                'v' => [
                  {
                    'c' => 'a',
                    'm' => 'i',
                    't' => 'watch_list_id',
                    'v' => @watch_list_event_poi1.id
                  },
                  {
                    'c' => 'a',
                    'm' => 'i',
                    't' => 'filter_ids',
                    'v' => [@stored_filter_poi.id]
                  }
                ]
              }],
              api: true
            )

            post api_v4_stored_filter_path(id: union_filter.id), params: {}, as: :json
            json_data = response.parsed_body

            assert_api_count_result(4)
            assert_equal([@event.id, @poi.id, @poi2.id, @event_poi.id].sort, json_data['@graph'].pluck('@id').sort)
          end

          # A filter nested under graph arrives with symbol keys: its union missed the String comparison
          # that singled union out and answered 500, raised by Array#to_h on the branches.
          test 'api/v4/endpoints parameter union nested in graph' do
            [[@event_poi, [@event]], [@poi, []]].each do |location, expected|
              params = {
                filter: {
                  graph: {
                    content_location: {
                      union: [
                        { contentId: { in: [location.id] } },
                        { contentId: { in: [@poi2.id] } }
                      ]
                    }
                  }
                }
              }
              post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json

              assert_response :success
              assert_equal(expected.pluck(:id), response.parsed_body['@graph'].pluck('@id'))
            end
          end

          # The string form of search used to be dropped from a union branch, which left that branch
          # without a condition and the union matching every content.
          test 'api/v4/endpoints parameter union with a search string' do
            params = {
              filter: {
                union: [
                  { search: 'xqzvwj' },
                  { contentId: { in: [@poi.id] } }
                ]
              }
            }
            post api_v4_stored_filter_path(id: @stored_filter.id), params:, as: :json

            assert_api_count_result(1)
            assert_equal([@poi.id], response.parsed_body['@graph'].pluck('@id'))
          end

          # see test/models/filter/nested_stored_filter_locale_test.rb
          test 'api/v4/endpoints parameter union evaluates its branches in the language of the request' do
            poi = create_content('POI', { 'name' => 'Seehütte am Lenkersee' })
            I18n.with_locale(:en) { poi.set_data_hash(data_hash: { name: 'Lakeside cabin' }) }
            perform_enqueued_jobs
            params = { filter: { union: [{ search: 'Lakeside' }] } }

            post api_v4_stored_filter_path(id: @stored_filter.id), params: params.merge(language: 'en'), as: :json

            assert_includes(response.parsed_body['@graph'].pluck('@id'), poi.id)

            post api_v4_stored_filter_path(id: @stored_filter.id), params: params.merge(language: 'de'), as: :json

            assert_not_includes(response.parsed_body['@graph'].pluck('@id'), poi.id)
          end
        end
      end
    end
  end
end
