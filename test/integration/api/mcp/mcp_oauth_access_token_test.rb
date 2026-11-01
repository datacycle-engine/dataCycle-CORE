# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Api
    module Mcp
      # The OAuth access token of a dataCycle login as an MCP credential - what Open WebUI forwards
      # for its signed in user (DataCycleCore::OauthAccessTokenStrategy).
      class McpOauthAccessTokenTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
        include DataCycleCore::McpTestHelper
        include DataCycleCore::AiCockpitTestHelper

        REDIRECT_URI = 'https://ai.example.com/oauth/oidc/callback'

        before(:all) do
          @user = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
          @other_user = DataCycleCore::User.find_by(email: 'admin@datacycle.at')
          @application = Doorkeeper::Application.create!(name: 'MCP OAuth test client', redirect_uri: REDIRECT_URI, scopes: 'openid mcp')
          @secret = @application.plaintext_secret
          @sign_in_application = Doorkeeper::Application.create!(name: 'Sign-in test client', redirect_uri: REDIRECT_URI)
          @sign_in_secret = @sign_in_application.plaintext_secret
          @endpoint = create_endpoint('mcp oauth test - own', @user)
          @other_endpoint = create_endpoint('mcp oauth test - someone else', @other_user)
        end

        test 'the global mount answers as the user the token was issued to' do
          assert_equal [@endpoint.id], listed_endpoint_ids(access_token(@user)) & [@endpoint.id, @other_endpoint.id]
          assert_includes listed_endpoint_ids(access_token(@other_user)), @other_endpoint.id
        end

        test 'the endpoint mount takes the token too' do
          jsonrpc_post('tools/list', {}, token: access_token(@user), endpoint_id: @endpoint.id)

          assert_response :success
          assert_equal DataCycleCore::Mcp::Servers::SingleEndpointServer::TOOLS.size, response.parsed_body.dig('result', 'tools')&.size
        end

        # Grafana's login token carries the same identity, but no service of it was meant to reach
        # the data - the scope is what says a token was.
        test 'a token without the mcp scope is refused' do
          jsonrpc_post('tools/list', {}, token: access_token(@user, scopes: 'openid profile'))

          assert_response :unauthorized
        end

        test 'an mcp token of an application registered without the scope is refused' do
          jsonrpc_post('tools/list', {}, token: access_token(@user, application: @sign_in_application))

          assert_response :unauthorized
        end

        test "a provisioned client's token works only while its user holds the client's permission" do
          guest = DataCycleCore::User.find_by(email: 'guest@datacycle.at')
          grant_ai_cockpit(@user)
          original_client_id = ENV.fetch('OPENWEBUI_OAUTH_CLIENT_ID', nil)

          jsonrpc_post('tools/list', {}, token: access_token(guest))

          assert_response :success

          ENV['OPENWEBUI_OAUTH_CLIENT_ID'] = @application.uid
          jsonrpc_post('tools/list', {}, token: access_token(guest))

          assert_response :unauthorized

          jsonrpc_post('tools/list', {}, token: access_token(@user))

          assert_response :success
        ensure
          ENV['OPENWEBUI_OAUTH_CLIENT_ID'] = original_client_id
        end

        test 'an expired token is refused' do
          jsonrpc_post('tools/list', {}, token: access_token(@user, expires_in: 60, created_at: 2.minutes.ago))

          assert_response :unauthorized
        end

        test 'a revoked token is refused' do
          token = access_token(@user)
          Doorkeeper::AccessToken.by_token(token).revoke

          jsonrpc_post('tools/list', {}, token:)

          assert_response :unauthorized
        end

        test 'the rest of the API still refuses it' do
          get api_v4_stored_filter_path(id: @endpoint.id), headers: { 'Authorization' => "Bearer #{access_token(@user)}" }

          assert_response :unauthorized
        end

        test "a user's API token keeps working beside it" do
          @user.update!(access_token: SecureRandom.hex) if @user.access_token.blank?

          jsonrpc_post('tools/list', {}, token: @user.access_token)

          assert_response :success
        end

        # Open WebUI refreshes the token shortly before it expires and drops its session when it
        # cannot, so a login that is to serve as an MCP credential has to come with a refresh token.
        test 'a login carrying the mcp scope can be refreshed into a token the mounts take' do
          tokens = exchange_code(scopes: 'mcp')

          assert_predicate tokens['refresh_token'], :present?

          post '/oauth/token', params: { grant_type: 'refresh_token', refresh_token: tokens['refresh_token'], client_id: @application.uid, client_secret: @secret }

          assert_response :success

          jsonrpc_post('tools/list', {}, token: response.parsed_body['access_token'])

          assert_response :success
          assert_predicate Doorkeeper::AccessToken.by_refresh_token(tokens['refresh_token']), :revoked?
        end

        test 'a login without the mcp scope comes without a refresh token' do
          assert_nil exchange_code(scopes: 'profile')['refresh_token']
        end

        # Doorkeeper offers the scope only where the feature was enabled at boot, but a token issued
        # before it was switched off still carries it.
        test 'neither the mounts nor a refresh take an mcp token while the ai_cockpit feature is disabled' do
          token = access_token(@user)

          DataCycleCore::Feature::AiCockpit.stub(:enabled?, false) do
            jsonrpc_post('tools/list', {}, token:)

            assert_response :unauthorized
            assert_nil exchange_code(scopes: 'mcp')['refresh_token']
          end
        end

        test 'a login carrying the mcp scope through an application registered without it comes without a refresh token' do
          assert_nil exchange_code(scopes: 'mcp', application: @sign_in_application, secret: @sign_in_secret)['refresh_token']
        end

        private

        def create_endpoint(name, user)
          DataCycleCore::StoredFilter.create!(name:, user_id: user.id, api: true, parameters: [{ 'c' => 'd', 't' => 'template_names', 'v' => ['Event'] }])
        end

        def access_token(user, application: @application, scopes: 'openid mcp', **attributes)
          Doorkeeper::AccessToken.create!(application:, resource_owner_id: user.id, scopes:, expires_in: 7200, **attributes).plaintext_token
        end

        def listed_endpoint_ids(token)
          jsonrpc_post('tools/call', { 'name' => 'list_endpoints', 'arguments' => {} }, token:)

          assert_response :success

          response.parsed_body.dig('result', 'structuredContent', 'data', 'endpoints').pluck('id')
        end

        # Stands in for the login: the grant a user's consent leaves behind, exchanged the way Open
        # WebUI's callback exchanges it. Without openid, so no ID token has to be signed.
        def exchange_code(scopes:, application: @application, secret: @secret)
          grant = Doorkeeper::AccessGrant.create!(application:, resource_owner_id: @user.id, redirect_uri: REDIRECT_URI, expires_in: 600, scopes:)

          post '/oauth/token', params: { grant_type: 'authorization_code', code: grant.plaintext_token, redirect_uri: REDIRECT_URI, client_id: application.uid, client_secret: secret }

          assert_response :success

          response.parsed_body
        end
      end
    end
  end
end
