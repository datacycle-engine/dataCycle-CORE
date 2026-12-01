# frozen_string_literal: true

require 'v4/base'

module DataCycleCore
  module Api
    module V4
      module Sort
        class AdvancedAttributeTest < DataCycleCore::V4::Base
          before(:all) do
            @routes = Engine.routes
            @poi = DataCycleCore::V4::DummyDataHelper.create_data('minimal_poi')
          end

          setup do
            sign_in(User.find_by(email: 'tester@datacycle.at'))
          end

          # SECURITY: see Filter::Sortable::Translated#sort_advanced_attribute
          test 'api/v4/things keeps a quote in an advanced attribute sort path out of the SQL' do
            post api_v4_things_path(sort: "advanced_attribute(x'y)", filter: { contentId: { in: [@poi.id] } })

            assert_response :success
            assert_equal([@poi.id], response.parsed_body['@graph'].pluck('@id'))
          end
        end
      end
    end
  end
end
