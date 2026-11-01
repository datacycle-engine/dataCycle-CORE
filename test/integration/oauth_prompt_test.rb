# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # OIDC Core 1.0 3.1.2.1: the prompt parameter of an authorization request for the openid scope.
  class OauthPromptTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    REDIRECT_URI = 'https://example.org/callback'
    CODE_REDIRECT = /\A#{Regexp.escape(REDIRECT_URI)}\?code=/

    setup do
      @application = Doorkeeper::Application.create!(name: 'Application', redirect_uri: REDIRECT_URI, trusted: true)
    end

    test 'prompt=login has a signed-in user sign in again, under another account too' do
      password = Devise.friendly_token
      user = build_throwaway_user(password:)
      sign_in(DataCycleCore::User.find_by(email: 'admin@datacycle.at'))

      get oauth_authorization_path, params: authorization_params(prompt: 'login')

      assert_redirected_to new_user_session_path

      post user_session_path, params: { user: { email: user.email, password: } }
      follow_redirect!

      assert_redirected_to(CODE_REDIRECT)
      assert_equal user.id, Doorkeeper::AccessGrant.by_token(Rack::Utils.parse_query(URI.parse(response.location).query)['code']).resource_owner_id
    end

    test 'prompt=login has a signed-out user sign in only once' do
      password = Devise.friendly_token
      user = build_throwaway_user(password:)

      get oauth_authorization_path, params: authorization_params(prompt: 'login')

      assert_redirected_to new_user_session_path

      post user_session_path, params: { user: { email: user.email, password: } }
      follow_redirect!

      assert_redirected_to(CODE_REDIRECT)
    end

    test 'prompt=none answers a signed-out user with login_required' do
      get oauth_authorization_path, params: authorization_params(prompt: 'none')

      assert_redirected_to(/\A#{Regexp.escape(REDIRECT_URI)}\?error=login_required&/o)
    end

    private

    def authorization_params(prompt:)
      { client_id: @application.uid, redirect_uri: REDIRECT_URI, response_type: 'code', scope: 'openid', prompt: }
    end
  end
end
