# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class OauthAuthorizationPagesTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    setup do
      sign_in(DataCycleCore::User.find_by(email: 'admin@datacycle.at'))
    end

    test 'an unknown client gets the error in the sign-in card' do
      get oauth_authorization_path, params: { client_id: 'unknown', redirect_uri: 'https://example.org/callback', response_type: 'code' }

      assert_response :unauthorized
      assert_select 'body.with-glass .oauth-authorization-message'
    end

    test 'the code for a native client shows in the sign-in card' do
      get native_oauth_authorization_path, params: { code: 'native-code' }

      assert_response :success
      assert_select 'body.with-glass #authorization_code', 'native-code'
    end
  end
end
