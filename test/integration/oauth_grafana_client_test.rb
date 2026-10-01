# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class OauthGrafanaClientTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    REDIRECT_URI = 'https://example.org/callback'

    setup do
      @grafana = Doorkeeper::Application.create!(name: 'Renamed Grafana', redirect_uri: REDIRECT_URI)
      @original_client_id = ENV.fetch('GRAFANA_OAUTH_CLIENT_ID', nil)
      ENV['GRAFANA_OAUTH_CLIENT_ID'] = @grafana.uid
    end

    teardown do
      ENV['GRAFANA_OAUTH_CLIENT_ID'] = @original_client_id
    end

    test 'the Grafana client keeps requiring the Grafana dashboards permission after a rename' do
      sign_in(DataCycleCore::User.find_by(email: 'guest@datacycle.at'))

      get oauth_authorization_path, params: authorization_params

      assert_response :unauthorized
    end

    test 'the Grafana client lets a user with the Grafana dashboards permission through' do
      sign_in(DataCycleCore::User.find_by(email: 'tester@datacycle.at'))

      get oauth_authorization_path, params: authorization_params

      assert_response :success
      assert_select 'form[action=?][method=post]', oauth_authorization_path
    end

    private

    def authorization_params
      { client_id: @grafana.uid, redirect_uri: REDIRECT_URI, response_type: 'code' }
    end
  end
end
