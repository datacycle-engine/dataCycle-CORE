# frozen_string_literal: true

require 'v4/base'

module DataCycleCore
  module Api
    module V4
      module Filter
        class AdvancedAttributeFilter < DataCycleCore::V4::Base
          setup do
            sign_in(User.find_by(email: 'tester@datacycle.at'))
          end

          before(:all) do
            @cs_a = DataCycleCore::V4::DummyDataHelper.create_data('charging_station')
            @cs_a.set_data_hash(partial_update: true, prevent_history: true, data_hash: {
              'title' => 'A',
              'dc_capacity' => 2,
              'amperage' => 3,
              'voltage' => 4,
              'power' => 11,
              'dc_nominal_capacity' => 15,
              'dcls_active' => true
            })

            @cs_b = DataCycleCore::V4::DummyDataHelper.create_data('charging_station')
            @cs_b.set_data_hash(partial_update: true, prevent_history: true, data_hash: {
              'title' => 'B',
              'dc_capacity' => 4,
              'amperage' => 6,
              'voltage' => 8,
              'power' => 22,
              'dc_nominal_capacity' => 30,
              'dcls_active' => false
            })
            @cs_c = DataCycleCore::V4::DummyDataHelper.create_data('charging_station')
            @cs_c.set_data_hash(partial_update: true, prevent_history: true, data_hash: {
              'title' => 'C',
              'dc_capacity' => 6,
              'amperage' => 9,
              'voltage' => 12,
              'power' => 33,
              'dc_nominal_capacity' => 45,
              'dcls_active' => false
            })
            perform_enqueued_jobs
          end

          test 'api/v4/things with filter for additional attribute' do
            post_params = {
              filter: {
                attribute: {
                  'dcls:capacity': {
                    in: {
                      equals: '4'
                    }
                  }
                }
              }
            }
            post api_v4_things_path(post_params)
            json_data = response.parsed_body

            assert_api_count_result(1)
            assert_equal(@cs_b.id, json_data['@graph'].first['@id'])

            post_params = {
              filter: {
                attribute: {
                  voltage: {
                    in: {
                      equals: '8'
                    }
                  }
                }
              }
            }
            post api_v4_things_path(post_params)

            assert_api_count_result(1)
            assert_equal(@cs_b.id, json_data['@graph'].first['@id'])

            post_params = {
              filter: {
                attribute: {
                  dcPower: {
                    in: {
                      equals: '22'
                    }
                  }
                }
              }
            }
            post api_v4_things_path(post_params)

            assert_api_count_result(1)
            assert_equal(@cs_b.id, json_data['@graph'].first['@id'])

            post_params = {
              filter: {
                attribute: {
                  dcNominalCapacity: {
                    in: {
                      equals: '30'
                    }
                  }
                }
              }
            }
            post api_v4_things_path(post_params)

            assert_api_count_result(1)
            assert_equal(@cs_b.id, json_data['@graph'].first['@id'])

            post_params = {
              filter: {
                attribute: {
                  dcAmperage: {
                    in: {
                      equals: '6'
                    }
                  }
                }
              }
            }
            post api_v4_things_path(post_params)
            json_data = response.parsed_body

            assert_api_count_result(1)
            assert_equal(@cs_b.id, json_data['@graph'].first['@id'])

            post_params = {
              filter: {
                attribute: {
                  amperage: {
                    in: {
                      equals: '6'
                    }
                  }
                }
              }
            }
            post api_v4_things_path(post_params)
            json_data = response.parsed_body

            assert_api_count_result(1)
            assert_equal(@cs_b.id, json_data['@graph'].first['@id'])
          end

          test 'api/v4/things with filter for boolean attribute' do
            post_params = {
              filter: {
                attribute: {
                  'dcls:active': {
                    in: {
                      bool: nil
                    }
                  }
                }
              }
            }

            post api_v4_things_path(post_params)
            json_data = response.parsed_body

            assert_predicate(json_data['errors'], :present?)
            assert_equal('Invalid Query Parameter', json_data['errors'].first['title'])

            post_params = {
              filter: {
                attribute: {
                  'dcls:active': {
                    in: {
                      bool: 12
                    }
                  }
                }
              }
            }

            post api_v4_things_path(post_params)
            json_data = response.parsed_body

            assert_predicate(json_data['errors'], :present?)
            assert_equal('Invalid Query Parameter', json_data['errors'].first['title'])

            post_params = {
              filter: {
                attribute: {
                  'dcls:active': {
                    in: {
                      bool: 'true'
                    }
                  }
                }
              }
            }

            post api_v4_things_path(post_params)
            json_data = response.parsed_body

            assert_predicate(json_data['errors'], :present?)
            assert_equal('Invalid Query Parameter', json_data['errors'].first['title'])

            post_params = {
              filter: {
                attribute: {
                  'dcls:active': {
                    in: {
                      bool: true
                    }
                  }
                }
              }
            }
            post api_v4_things_path,
                 params: post_params,
                 as: :json

            json_data = response.parsed_body

            assert_api_count_result(1)
            assert_equal(@cs_a.id, json_data['@graph'].first['@id'])

            post_params = {
              filter: {
                attribute: {
                  'dcls:active': {
                    in: {
                      bool: false
                    }
                  }
                }
              }
            }

            post api_v4_things_path,
                 params: post_params,
                 as: :json

            json_data = response.parsed_body

            assert_api_count_result(2)
            assert_equal([@cs_b.id, @cs_c.id].sort, json_data['@graph'].pluck('@id').sort)
          end

          test 'api/v4/things with filter[attribute][{attributeName}][notIn][bool]' do
            post_params = {
              filter: {
                attribute: {
                  'dcls:active': {
                    notIn: {
                      bool: true
                    }
                  }
                }
              }
            }

            post api_v4_things_path,
                 params: post_params,
                 as: :json

            json_data = response.parsed_body

            assert_api_count_result(2)
            assert_equal([@cs_b.id, @cs_c.id].sort, json_data['@graph'].pluck('@id').sort)

            post_params = {
              filter: {
                attribute: {
                  'dcls:active': {
                    notIn: {
                      bool: false
                    }
                  }
                }
              }
            }

            post api_v4_things_path,
                 params: post_params,
                 as: :json

            json_data = response.parsed_body

            assert_api_count_result(1)
            assert_equal(@cs_a.id, json_data['@graph'].first['@id'])
          end

          # Hosts configure advanced attributes by path, e.g. contact_info.email, so their API names contain
          # dots. They stay valid only because the name is a key of the attribute wrapper, which
          # ApiService::FilterValidation#validate_api_filters takes out before #reject_dotted_keys! runs.
          test 'api/v4/things with filter for a dotted advanced attribute path' do
            organization = create_content('Organization', { name: 'Dotted', contact_info: { email: 'dotted@example.com' } })
            create_content('Organization', { name: 'Other', contact_info: { email: 'other@example.com' } })

            DataCycleCore::Feature::AdvancedFilter.stub(:available_advanced_attribute_filters, { 'contact_info.email' => { 'type' => 'string' } }) do
              post api_v4_things_path(filter: { attribute: { 'contactInfo.email': { in: { like: 'dotted@' } } } })
            end
            json_data = response.parsed_body

            assert_api_count_result(1)
            assert_equal(organization.id, json_data['@graph'].first['@id'])
          end
        end
      end
    end
  end
end
