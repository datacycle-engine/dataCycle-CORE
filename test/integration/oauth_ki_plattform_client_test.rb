# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class OauthKiPlattformClientTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    CLIENT_ID = 'ki-plattform-client-id'
    REDIRECT_URI = 'https://ai-platform.datacycle.cloud/sso/callback'
    CODE_REDIRECT = /\A#{Regexp.escape(REDIRECT_URI)}\?code=/

    setup do
      @original_client_id = ENV.fetch('KI_PLATTFORM_OAUTH_CLIENT_ID', nil)
      @original_client_secret = ENV.fetch('KI_PLATTFORM_OAUTH_CLIENT_SECRET', nil)
      @original_trusted_client_ids = DataCycleCore.oauth_trusted_client_ids
      ENV['KI_PLATTFORM_OAUTH_CLIENT_ID'] = CLIENT_ID
      ENV['KI_PLATTFORM_OAUTH_CLIENT_SECRET'] = 'ki-plattform-client-secret'
      DataCycleCore.oauth_trusted_client_ids = []
      DataCycleCore.load_configurations_for_file('oauth_trusted_client_ids')

      DataCycleCore::RakeTaskService.invoke('dc:oauth:clients:upsert_ki_plattform')
    end

    teardown do
      ENV['KI_PLATTFORM_OAUTH_CLIENT_ID'] = @original_client_id
      ENV['KI_PLATTFORM_OAUTH_CLIENT_SECRET'] = @original_client_secret
      DataCycleCore.oauth_trusted_client_ids = @original_trusted_client_ids
    end

    test 'the KI-Plattform receives the code for its sign-in without the consent screen' do
      sign_in(DataCycleCore::User.find_by(email: 'guest@datacycle.at'))

      get oauth_authorization_path, params: { client_id: CLIENT_ID, redirect_uri: REDIRECT_URI, response_type: 'code', scope: 'openid email profile roles groups' }

      assert_redirected_to(CODE_REDIRECT)
    end

    test 'a second upsert restores the KI-Plattform client in place' do
      Doorkeeper::Application.find_by!(uid: CLIENT_ID).update!(name: 'Renamed', redirect_uri: 'https://example.org/callback')
      ENV['KI_PLATTFORM_OAUTH_CLIENT_SECRET'] = 'rotated-client-secret'

      DataCycleCore::RakeTaskService.invoke('dc:oauth:clients:upsert_ki_plattform')

      application = Doorkeeper::Application.find_by!(uid: CLIENT_ID)

      assert_equal ['KI-Plattform', REDIRECT_URI, 'rotated-client-secret'], [application.name, application.redirect_uri, application.secret]
    end
  end
end
