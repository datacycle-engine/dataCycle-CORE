# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Api
    module V3
      class CreativeWorkTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
        before(:all) do
          DataCycleCore::Thing.delete_all
        end

        setup do
          sign_in(User.find_by(email: 'tester@datacycle.at'))
        end

        test 'api for article' do
          name = "test_artikel_#{Time.now.getutc.to_i}"
          post things_path, params: {
            thing: {
              datahash: {
                name:
              }
            },
            table: 'things',
            template: 'Artikel',
            locale: 'de'
          }

          assert_equal 'Artikel wurde erfolgreich erstellt.', flash[:success]

          content = DataCycleCore::Thing.where_translated_value(name:).first

          get api_v3_thing_path(id: content)

          assert_response :success
          assert_equal 'application/json; charset=utf-8', response.content_type
          json_data = response.parsed_body

          assert_equal name, json_data['headline']
        end

        test 'externalIdentifier lists the primary origin ahead of an older connection' do
          content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'v3 externalIdentifier order' })
          content.add_external_system_data(DataCycleCore::ExternalSystem.find_by(identifier: 'local-system'), nil, 'success', 'duplicate', 'DUP-1')
          content.update!(external_source_id: DataCycleCore::ExternalSystem.find_by(identifier: 'remote-system').id, external_key: 'PRIM-1')

          get api_v3_thing_path(id: content)

          assert_response :success
          assert_equal ['PRIM-1', 'DUP-1'], response.parsed_body['externalIdentifier'].pluck('value')
        end

        test 'externalIdentifier names the system of a primary origin without a key' do
          content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'v3 keyless externalIdentifier' })
          content.update!(external_source_id: DataCycleCore::ExternalSystem.find_by(identifier: 'remote-system').id, external_key: nil)

          get api_v3_thing_path(id: content)

          assert_response :success
          assert_equal [{ '@type' => 'PropertyValue', 'propertyID' => 'remote-system', 'value' => nil }], response.parsed_body['externalIdentifier']
        end
      end
    end
  end
end
