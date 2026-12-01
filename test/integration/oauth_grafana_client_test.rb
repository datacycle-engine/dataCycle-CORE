# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class OauthGrafanaClientTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    REDIRECT_URI = 'https://example.org/callback'
    CODE_REDIRECT = /\A#{Regexp.escape(REDIRECT_URI)}\?code=/

    setup do
      @grafana = Doorkeeper::Application.create!(name: 'Renamed Grafana', redirect_uri: REDIRECT_URI, trusted: true)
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

    test 'the Grafana client signs a user with the Grafana dashboards permission in without the consent screen' do
      sign_in(DataCycleCore::User.find_by(email: 'tester@datacycle.at'))

      get oauth_authorization_path, params: authorization_params

      assert_redirected_to(CODE_REDIRECT)
    end

    test 'the Grafana client signs a super admin without a Pixelpoint login in' do
      sign_in(build_throwaway_user(role_id: DataCycleCore::Role.find_by(name: 'super_admin').id))

      get oauth_authorization_path, params: authorization_params

      assert_redirected_to(CODE_REDIRECT)
    end

    test 'the Grafana client has a signed-out user sign in before it checks the Grafana dashboards permission' do
      password = Devise.friendly_token
      user = build_throwaway_user(password:, role_id: DataCycleCore::Role.find_by(name: 'guest').id)

      get oauth_authorization_path, params: authorization_params

      assert_redirected_to new_user_session_path

      post user_session_path, params: { user: { email: user.email, password: } }
      follow_redirect!

      assert_response :unauthorized
    end

    test 'the Grafana client answers prompt=none of a signed-out user with login_required' do
      get oauth_authorization_path, params: authorization_params.merge(scope: 'openid', prompt: 'none')

      assert_redirected_to(/\A#{Regexp.escape(REDIRECT_URI)}\?error=login_required&/o)
    end

    private

    def authorization_params
      { client_id: @grafana.uid, redirect_uri: REDIRECT_URI, response_type: 'code' }
    end
  end
end
