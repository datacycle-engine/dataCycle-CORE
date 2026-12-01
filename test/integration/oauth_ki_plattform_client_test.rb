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
      ENV['KI_PLATTFORM_OAUTH_CLIENT_ID'] = CLIENT_ID
      ENV['KI_PLATTFORM_OAUTH_CLIENT_SECRET'] = 'ki-plattform-client-secret'

      DataCycleCore::RakeTaskService.invoke('dc:oauth:clients:upsert_ki_plattform')
    end

    teardown do
      ENV['KI_PLATTFORM_OAUTH_CLIENT_ID'] = @original_client_id
      ENV['KI_PLATTFORM_OAUTH_CLIENT_SECRET'] = @original_client_secret
    end

    test 'the KI-Plattform receives the code for its sign-in without the consent screen' do
      sign_in(DataCycleCore::User.find_by(email: 'guest@datacycle.at'))

      get oauth_authorization_path, params: { client_id: CLIENT_ID, redirect_uri: REDIRECT_URI, response_type: 'code', scope: 'openid email profile roles groups' }

      assert_redirected_to(CODE_REDIRECT)
    end

    # The central instance asks for the scope where the discovery document lists it, to hand its
    # portal a token for the tiles of the AI cockpit (AiCockpitAccessTokenStrategy).
    test 'the KI-Plattform receives the code for the ai_cockpit scope as well' do
      sign_in(DataCycleCore::User.find_by(email: 'guest@datacycle.at'))

      get oauth_authorization_path, params: { client_id: CLIENT_ID, redirect_uri: REDIRECT_URI, response_type: 'code', scope: 'openid email profile roles groups ai_cockpit' }

      assert_redirected_to(CODE_REDIRECT)
    end

    test 'a second upsert restores the KI-Plattform client in place' do
      Doorkeeper::Application.find_by!(uid: CLIENT_ID).update!(name: 'Renamed', redirect_uri: 'https://example.org/callback', scopes: 'openid', trusted: false)
      ENV['KI_PLATTFORM_OAUTH_CLIENT_SECRET'] = 'rotated-client-secret'

      DataCycleCore::RakeTaskService.invoke('dc:oauth:clients:upsert_ki_plattform')

      application = Doorkeeper::Application.find_by!(uid: CLIENT_ID)

      assert_equal ['KI-Plattform', REDIRECT_URI, 'openid email profile roles groups ai_cockpit', 'rotated-client-secret', true], [application.name, application.redirect_uri, application.scopes.to_s, application.secret, application.trusted?]
    end

    # datacycle-docker runs dc:oauth:clients:upsert on every start of web, so a scope or a secret
    # changed in the KI-Plattform's client reaches every instance without a data migration.
    test 'the upsert on every start registers the KI-Plattform client as well, and skips it without its environment' do
      Doorkeeper::Application.find_by!(uid: CLIENT_ID).update!(scopes: 'openid email profile roles groups')

      output, = capture_io { DataCycleCore::RakeTaskService.invoke('dc:oauth:clients:upsert') }

      assert_includes output, "KI-Plattform: registered for #{REDIRECT_URI}"
      assert Doorkeeper::Application.find_by!(uid: CLIENT_ID).scopes.exists?('ai_cockpit')

      ENV['KI_PLATTFORM_OAUTH_CLIENT_SECRET'] = nil
      output, = capture_io { DataCycleCore::RakeTaskService.invoke('dc:oauth:clients:upsert') }

      assert_includes output, 'KI-Plattform: KI_PLATTFORM_OAUTH_CLIENT_SECRET not set, skipping'
    end
  end
end
