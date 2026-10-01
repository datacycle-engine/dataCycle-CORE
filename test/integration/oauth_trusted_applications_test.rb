# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class OauthTrustedApplicationsTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    REDIRECT_URI = 'https://example.org/callback'
    CODE_REDIRECT = /\A#{Regexp.escape(REDIRECT_URI)}\?code=/

    setup do
      sign_in(DataCycleCore::User.find_by(email: 'admin@datacycle.at'))
    end

    test 'the Grafana client id is trusted out of the box' do
      original_client_id = ENV.fetch('GRAFANA_OAUTH_CLIENT_ID', nil)
      original_trusted_client_ids = DataCycleCore.oauth_trusted_client_ids
      ENV['GRAFANA_OAUTH_CLIENT_ID'] = 'grafana-client-id'
      DataCycleCore.oauth_trusted_client_ids = []
      DataCycleCore.load_configurations_for_file('oauth_trusted_client_ids')

      assert_includes DataCycleCore.oauth_trusted_client_ids, 'grafana-client-id'
    ensure
      ENV['GRAFANA_OAUTH_CLIENT_ID'] = original_client_id
      DataCycleCore.oauth_trusted_client_ids = original_trusted_client_ids
    end

    test 'an application on the trusted list receives the code without the consent screen' do
      application = create_application('Trusted Application')

      DataCycleCore.stub(:oauth_trusted_client_ids, [application.uid]) do
        get oauth_authorization_path, params: authorization_params(application)
      end

      assert_redirected_to(CODE_REDIRECT)
    end

    test 'an application missing from the trusted list shows the consent screen, even under a trusted name' do
      trusted_application = create_application('Trusted Application')

      DataCycleCore.stub(:oauth_trusted_client_ids, [trusted_application.uid]) do
        get oauth_authorization_path, params: authorization_params(create_application('Trusted Application'))
      end

      assert_response :success
      assert_select 'form[action=?][method=post]', oauth_authorization_path
    end

    private

    def create_application(name)
      Doorkeeper::Application.create!(name:, redirect_uri: REDIRECT_URI)
    end

    def authorization_params(application)
      { client_id: application.uid, redirect_uri: REDIRECT_URI, response_type: 'code' }
    end
  end
end
