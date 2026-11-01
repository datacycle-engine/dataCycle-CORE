# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class OauthTrustedApplicationsTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    REDIRECT_URI = 'https://example.org/callback'
    CODE_REDIRECT = /\A#{Regexp.escape(REDIRECT_URI)}\?code=/

    setup do
      sign_in(DataCycleCore::User.find_by(email: 'admin@datacycle.at'))
    end

    test 'an application marked trusted receives the code without the consent screen' do
      get oauth_authorization_path, params: authorization_params(create_application(trusted: true))

      assert_redirected_to(CODE_REDIRECT)
    end

    test 'an application not marked trusted shows the consent screen in the sign-in card' do
      get oauth_authorization_path, params: authorization_params(create_application)

      assert_response :success
      assert_select 'body.with-glass form[action=?][method=post]', oauth_authorization_path
    end

    test 'an application marked trusted that asks for form_post gets the code posted from the sign-in card' do
      get oauth_authorization_path, params: authorization_params(create_application(trusted: true)).merge(response_mode: 'form_post')

      assert_response :success
      assert_select 'body.with-glass form[action=?] input[name=code]', REDIRECT_URI
      assert_select 'script', /redirect_form/
    end

    test 'a public application marked trusted still shows the consent screen' do
      get oauth_authorization_path, params: authorization_params(create_application(trusted: true, confidential: false))

      assert_response :success
      assert_select 'form[action=?][method=post]', oauth_authorization_path
    end

    private

    def create_application(**attributes)
      Doorkeeper::Application.create!(name: 'Application', redirect_uri: REDIRECT_URI, **attributes)
    end

    def authorization_params(application)
      { client_id: application.uid, redirect_uri: REDIRECT_URI, response_type: 'code' }
    end
  end
end
