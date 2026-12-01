# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Api
    module V1
      # A SyncAPI request is logged with its version, as sync_api_v1, the way the other APIs log
      # api_v4 or mvt_v1: the Grafana API dashboard counts API usage by that activity type.
      class SyncApiActivityTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
        before(:all) do
          @user = User.find_by(email: 'tester@datacycle.at')
          @routes = Engine.routes
          @stored_filter = DataCycleCore::StoredFilter.create!(name: 'sync api activity test', user_id: @user.id, api: true, parameters: [])
        end

        setup do
          sign_in(@user)
        end

        test 'a request is logged as sync_api_v1' do
          assert_difference -> { @user.activities.where(activity_type: 'sync_api_v1').count }, 1 do
            post sync_api_v1_stored_filter_path(id: @stored_filter.id)
          end

          assert_response :success
        end
      end
    end
  end
end
