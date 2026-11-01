# frozen_string_literal: true

require 'v4/base'

module DataCycleCore
  module Api
    module V4
      module Filter
        class ScheduleTest < DataCycleCore::V4::Base
          # 8.days.ago - 5.days.ago
          # 5.days.ago - 5.days
          # today - tomorrow
          # 5.days - 10.days
          before(:all) do
            DataCycleCore::Thing.delete_all

            @event_a = DataCycleCore::V4::DummyDataHelper.create_data('minimal_event')
            schedule_a = DataCycleCore::TestPreparations.generate_schedule(8.days.ago.midday, 5.days.ago, 1.hour).serialize_schedule_object
            @event_a.set_data_hash(partial_update: true, prevent_history: true, data_hash: { event_schedule: [schedule_a.schedule_object.to_hash] })

            @event_b = DataCycleCore::V4::DummyDataHelper.create_data('minimal_event')
            schedule_b = DataCycleCore::TestPreparations.generate_schedule(5.days.ago.midday, 5.days.from_now, 1.hour).serialize_schedule_object
            @event_b.set_data_hash(partial_update: true, prevent_history: true, data_hash: { event_schedule: [schedule_b.schedule_object.to_hash] })

            @event_c = DataCycleCore::V4::DummyDataHelper.create_data('minimal_event')
            schedule_c = DataCycleCore::TestPreparations.generate_schedule(Time.zone.now.beginning_of_day, 1.day.from_now, 1.hour).serialize_schedule_object
            @event_c.set_data_hash(partial_update: true, prevent_history: true, data_hash: { event_schedule: [schedule_c.schedule_object.to_hash] })

            @event_d = DataCycleCore::V4::DummyDataHelper.create_data('minimal_event')
            schedule_d = DataCycleCore::TestPreparations.generate_schedule(5.days.from_now.midday, 10.days.from_now, 1.hour).serialize_schedule_object
            @event_d.set_data_hash(partial_update: true, prevent_history: true, data_hash: { event_schedule: [schedule_d.schedule_object.to_hash] })

            @food_establishment_e = DataCycleCore::V4::DummyDataHelper.create_data('food_establishment')
            schedule_e = DataCycleCore::TestPreparations.generate_schedule(Time.zone.now.beginning_of_day, 1.day.from_now, 1.hour).serialize_schedule_object
            @food_establishment_e.set_data_hash(partial_update: true, prevent_history: true, data_hash: { opening_hours_specification: [schedule_e.schedule_object.to_hash] })

            @food_establishment_f = DataCycleCore::V4::DummyDataHelper.create_data('food_establishment')
            schedule_f = DataCycleCore::TestPreparations.generate_schedule(Time.zone.now.beginning_of_day, 1.day.from_now, 1.hour).serialize_schedule_object
            schedule_g = DataCycleCore::TestPreparations.generate_schedule(Time.zone.now.beginning_of_day, 1.day.from_now, 1.hour).serialize_schedule_object
            @food_establishment_f.set_data_hash(partial_update: true, prevent_history: true, data_hash: { opening_hours_specification: [schedule_f.schedule_object.to_hash], dining_hours_specification: [schedule_g.schedule_object.to_hash] })

            @thing_count = DataCycleCore::Thing.where.not(content_type: 'embedded').count
          end

          test 'api/v4/things parameter filter[attribute][schedule]' do
            params = {}
            post api_v4_things_path(params)

            assert_api_count_result(@thing_count)

            # find all events
            params = {
              fields: 'dct:modified,startDate,endDate',
              filter: {
                attribute: {
                  schedule: {
                    in: {
                      min: 7.days.ago.to_fs(:iso8601)
                    }
                  }
                }
              }
            }
            post api_v4_things_path(params)

            assert_api_count_result(4)

            params = {
              fields: 'dct:modified,startDate,endDate',
              filter: {
                attribute: {
                  schedule: {
                    in: {
                      min: 2.days.from_now.to_fs(:iso8601)
                    }
                  }
                }
              }
            }
            post api_v4_things_path(params)

            assert_api_count_result(2)

            params = {
              fields: 'dct:modified,startDate,endDate',
              filter: {
                attribute: {
                  schedule: {
                    in: {
                      min: 2.days.from_now.to_fs(:iso8601),
                      max: 3.days.from_now.to_fs(:iso8601)
                    }
                  }
                }
              }
            }
            post api_v4_things_path(params)

            assert_api_count_result(1)

            params = {
              fields: 'dct:modified,startDate,endDate',
              filter: {
                attribute: {
                  schedule: {
                    in: {
                      max: 3.days.from_now.to_fs(:iso8601)
                    }
                  }
                }
              }
            }
            post api_v4_things_path(params)

            assert_api_count_result(3)

            params = {
              fields: 'dct:modified,startDate,endDate',
              filter: {
                attribute: {
                  schedule: {
                    in: {
                      min: Time.zone.now.beginning_of_day.to_fs(:iso8601),
                      max: Time.zone.now.end_of_day.to_fs(:iso8601)
                    }
                  }
                }
              }
            }
            post api_v4_things_path(params)

            assert_api_count_result(2)

            params = {
              fields: 'dct:modified,startDate,endDate',
              filter: {
                attribute: {
                  schedule: {
                    in: {
                      min: 9.days.from_now.to_fs(:iso8601),
                      max: 20.days.from_now.to_fs(:iso8601)
                    }
                  }
                }
              }
            }
            post api_v4_things_path(params)

            assert_api_count_result(1)

            json_data = response.parsed_body

            assert_equal(@event_d.id, json_data['@graph'].first['@id'])

            params = {
              fields: 'dct:modified,startDate,endDate',
              filter: {
                attribute: {
                  schedule: {
                    in: {
                      min: 20.days.ago.to_fs(:iso8601),
                      max: 7.days.ago.to_fs(:iso8601)
                    }
                  }
                }
              }
            }
            post api_v4_things_path(params)

            assert_api_count_result(1)

            json_data = response.parsed_body

            assert_equal(@event_a.id, json_data['@graph'].first['@id'])
          end

          test 'api/v4/things parameter filter[schedule]' do
            post api_v4_things_path({
              fields: 'dct:modified,startDate,endDate',
              filter: {
                schedule: {
                  in: {
                    min: 7.days.ago.to_fs(:iso8601)
                  }
                }
              }
            })

            assert_api_count_result(6)
          end

          test 'api/v4/things parameter filter[attribute][openingHoursSpecification]' do
            post api_v4_things_path({
              fields: 'dct:modified,startDate,endDate',
              filter: {
                attribute: {
                  openingHoursSpecification: {
                    in: {
                      min: 7.days.ago.to_fs(:iso8601)
                    }
                  }
                }
              }
            })

            assert_api_count_result(2)
          end

          test 'api/v4/things parameter filter[attribute][dc:diningHoursSpecification]' do
            post api_v4_things_path({
              fields: 'dct:modified,startDate,endDate',
              filter: {
                attribute: {
                  'dc:diningHoursSpecification': {
                    in: {
                      min: 7.days.ago.to_fs(:iso8601)
                    }
                  }
                }
              }
            })

            assert_api_count_result(1)
          end

          # #49708: a bound may be relative to now, as the dashboard's in_schedule filter sends it
          test 'api/v4/things parameter filter[schedule] with relative bounds' do
            post api_v4_things_path({
              fields: 'dct:modified',
              filter: {
                schedule: {
                  in: {
                    min: { n: 7, unit: 'day', mode: 'm' }
                  }
                }
              }
            })

            assert_api_count_result(6)

            post api_v4_things_path({
              fields: 'dct:modified',
              filter: {
                schedule: {
                  all: {
                    in: {
                      max: { n: 7, unit: 'day' }
                    }
                  }
                }
              }
            })

            assert_api_count_result(1)
          end

          test 'api/v4/things parameter filter[attribute][eventSchedule] with relative and mixed bounds' do
            post api_v4_things_path({
              fields: 'dct:modified',
              filter: {
                attribute: {
                  eventSchedule: {
                    in: {
                      min: { n: 2, unit: 'day', mode: 'p' },
                      max: { n: 72, unit: 'hour', mode: 'p' }
                    }
                  }
                }
              }
            })

            assert_api_count_result(1)

            post api_v4_things_path({
              fields: 'dct:modified',
              filter: {
                attribute: {
                  eventSchedule: {
                    in: {
                      min: 2.days.from_now.to_fs(:iso8601),
                      max: { n: 3, unit: 'day', mode: 'p' }
                    }
                  }
                }
              }
            })

            assert_api_count_result(1)
          end

          test 'api/v4/things parameter filter[schedule][all] ignores schedule_exceptions' do
            original_exceptions = DataCycleCore.features[:advanced_filter][:config][:schedule_exceptions]
            DataCycleCore.features[:advanced_filter][:config][:schedule_exceptions] = ['opening_hours_specification']
            DataCycleCore::Feature::AdvancedFilter.reload

            post api_v4_things_path({
              fields: 'dct:modified',
              filter: {
                schedule: {
                  in: {
                    min: 7.days.ago.to_fs(:iso8601)
                  }
                }
              }
            })

            assert_api_count_result(5)

            post api_v4_things_path({
              fields: 'dct:modified',
              filter: {
                schedule: {
                  all: {
                    in: {
                      min: 7.days.ago.to_fs(:iso8601)
                    }
                  }
                }
              }
            })

            assert_api_count_result(6)
          ensure
            DataCycleCore.features[:advanced_filter][:config][:schedule_exceptions] = original_exceptions
            DataCycleCore::Feature::AdvancedFilter.reload
          end
        end
      end
    end
  end
end
