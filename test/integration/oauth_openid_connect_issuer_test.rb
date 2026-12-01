# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # OIDC Discovery 1.0 4.3: a client fetches <issuer>/.well-known/openid-configuration and rejects the
  # document unless its issuer is identical to that URL prefix and to the iss of every ID token.
  class OauthOpenidConnectIssuerTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    INSTANCE_URL_OPTIONS = { host: 'datacycle.example.com', protocol: 'https' }.freeze
    INSTANCE_URL = 'https://datacycle.example.com'

    setup do
      @original_default_url_options = Rails.application.config.action_mailer.default_url_options
      Rails.application.config.action_mailer.default_url_options = INSTANCE_URL_OPTIONS
    end

    teardown do
      Rails.application.config.action_mailer.default_url_options = @original_default_url_options
    end

    test 'the discovery document names the instance URL it is served under as issuer' do
      get "#{INSTANCE_URL}/.well-known/openid-configuration"

      assert_equal INSTANCE_URL, response.parsed_body['issuer']
    end

    test 'the discovery document lists its endpoints under the protocol of its issuer' do
      get "#{INSTANCE_URL}/.well-known/openid-configuration"

      assert_endpoints_under 'https'
    end

    test 'an http instance lists its endpoints under http even in production' do
      Rails.application.config.action_mailer.default_url_options = INSTANCE_URL_OPTIONS.merge(protocol: 'http')

      # the gem's own default protocol is https in production only
      Rails.stub(:env, ActiveSupport::StringInquirer.new('production')) do
        get 'http://datacycle.example.com/.well-known/openid-configuration'
      end

      assert_endpoints_under 'http'
    end

    test 'ID tokens name the issuer of the discovery document' do
      get "#{INSTANCE_URL}/.well-known/openid-configuration"

      assert_equal response.parsed_body['issuer'], id_token_claims[:iss]
    end

    private

    def assert_endpoints_under(protocol)
      ['authorization_endpoint', 'token_endpoint', 'userinfo_endpoint', 'jwks_uri'].each do |endpoint|
        assert_equal protocol, URI(response.parsed_body[endpoint]).scheme, endpoint
      end
    end

    # The claims rather than the signed token: signing needs the instance's private key, which the test suite does not set up.
    def id_token_claims
      access_token = Doorkeeper::AccessToken.new(
        application: Doorkeeper::Application.new(uid: 'oidc-client'),
        resource_owner_id: DataCycleCore::User.find_by(email: 'guest@datacycle.at').id,
        scopes: 'openid'
      )

      Doorkeeper::OpenidConnect::IdToken.new(access_token).claims
    end
  end
end
