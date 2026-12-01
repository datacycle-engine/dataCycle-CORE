# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # The OAuth access token of a dataCycle login on the tiles of the AI cockpit's start page and on the
  # user API's user creation, as the KI-Plattform's central instance hands it to its portal
  # (AiCockpitAccessTokenStrategy).
  class AiCockpitAccessTokenTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    include DataCycleCore::AiCockpitTestHelper
    include DataCycleCore::McpTestHelper

    Fake = DataCycleCore::N8nPublicApiFake
    OWNER = N8N_OWNER_CREDENTIALS.first
    REDIRECT_URI = 'https://central.example.com/sso/callback'

    before(:all) do
      @application = Doorkeeper::Application.create!(name: 'aiCockpit token test client', redirect_uri: REDIRECT_URI, scopes: 'openid ai_cockpit')
      @secret = @application.plaintext_secret
      @mcp_application = Doorkeeper::Application.create!(name: 'aiCockpit MCP test client', redirect_uri: REDIRECT_URI, scopes: 'openid mcp')
      @sign_in_application = Doorkeeper::Application.create!(name: 'aiCockpit sign-in test client', redirect_uri: REDIRECT_URI)
      @sign_in_secret = @sign_in_application.plaintext_secret
    end

    setup do
      @tester = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
      Rails.cache.clear
    end

    def access_token(user = @tester, application: @application, scopes: 'openid ai_cockpit', **attributes)
      Doorkeeper::AccessToken.create!(application:, resource_owner_id: user.id, scopes:, expires_in: 7200, **attributes).plaintext_token
    end

    def bearer(token)
      { 'Authorization' => "Bearer #{token}", 'Accept' => 'application/json' }
    end

    def get_chats(token, chats = [])
      DataCycleCore::OpenWebuiChats.stub(:recent, chats) { get_with_openwebui(ai_cockpit_chats_path, headers: bearer(token)) }
    end

    def own_n8n_account
      DataCycleCore::N8nAccount.create!(user: @tester, n8n_user_id: 'n8n-user-id', email: 'jane@example.com', password: 'Stored1Secret')
    end

    # a member's own workflow that runs and failed yesterday, and a shared one that runs daily at 8:00
    def apis
      {
        'jane@example.com' => Fake.new(
          workflows: [Fake.workflow('own1', name: 'Wochenbericht', project_id: 'project-jane@example.com', nodes: [Fake.schedule_trigger(disabled: true), Fake.called_trigger])],
          executions: { 'own1' => Fake.execution('41', 'own1', 'error', 1.day.ago) }
        ),
        OWNER => Fake.new(workflows: [Fake.workflow('shared1', name: 'Wetterbericht', project_id: "project-#{OWNER}", nodes: [Fake.schedule_trigger({ 'triggerAtHour' => 8 })])])
      }
    end

    # Stands in for the login of the central instance: the grant a user's consent leaves behind,
    # exchanged as its callback does. Without openid, so no ID token has to be signed.
    def exchange_code(scopes:, application: @application, secret: @secret)
      grant = Doorkeeper::AccessGrant.create!(application:, resource_owner_id: @tester.id, redirect_uri: REDIRECT_URI, expires_in: 600, scopes:)

      post '/oauth/token', params: { grant_type: 'authorization_code', code: grant.plaintext_token, redirect_uri: REDIRECT_URI, client_id: application.uid, client_secret: secret }

      assert_response :success

      response.parsed_body
    end

    def with_forgery_protection
      previous = ActionController::Base.allow_forgery_protection
      ActionController::Base.allow_forgery_protection = true
      yield
    ensure
      ActionController::Base.allow_forgery_protection = previous
    end

    test 'the chats tile answers JSON with links into Open WebUI' do
      grant_ai_cockpit(@tester)
      chat = DataCycleCore::OpenWebuiChats::Chat.new(id: 'chat-1', title: 'Wochenende', snippet: 'Am Samstag', updated_at: Time.zone.local(2026, 10, 28, 9, 30))

      get_chats(access_token, [chat])

      assert_response :success
      assert_equal 'https://ai.example.com', response.parsed_body['url']
      assert_equal [{ 'id' => 'chat-1', 'title' => 'Wochenende', 'snippet' => 'Am Samstag', 'updated_at' => chat.updated_at.as_json, 'url' => 'https://ai.example.com/c/chat-1' }], response.parsed_body['chats']
    end

    test "the workflows tile answers JSON with the tile's cards, linking into n8n only where the user opens them" do
      grant_ai_cockpit(@tester)
      own_n8n_account

      with_n8n_logins(apis) { get(ai_cockpit_workflows_path, headers: bearer(access_token)) }

      assert_response :success
      assert_equal [new_n8n_session_url, false], response.parsed_body.values_at('url', 'stale')

      own, shared = response.parsed_body['groups']

      assert_equal ['own', true, new_n8n_session_url(return_to: '/n8n/workflow/new')], own.values_at('kind', 'own', 'new_workflow_url')
      assert_equal ['own1', 'Wochenbericht', true, new_n8n_session_url(return_to: '/n8n/workflow/own1')], own['cards'].first.values_at('id', 'name', 'runnable', 'url')
      assert_equal ['41', 'error', new_n8n_session_url(return_to: '/n8n/workflow/own1/executions/41')], own['cards'].first['last_execution'].values_at('id', 'status', 'url')
      assert_equal ['shared', false, nil], shared.values_at('kind', 'own', 'new_workflow_url')
      assert_equal [{ 'kind' => 'schedule', 'hour' => 8, 'minute' => 0 }, true, nil], shared['cards'].first.values_at('trigger', 'active', 'url')
    end

    test 'the workflow actions take the token without a CSRF token' do
      grant_ai_cockpit(@tester)
      own_n8n_account

      with_forgery_protection do
        with_n8n_logins(apis) { patch(ai_cockpit_workflow_active_path('own1'), params: { active: true }.to_json, headers: bearer(access_token).merge('Content-Type' => 'application/json')) }

        assert_response :success

        DataCycleCore::N8nStarter.stub(:start, '42') do
          with_n8n_logins(apis) { post(ai_cockpit_workflow_run_path('own1'), headers: bearer(access_token)) }
        end

        assert_response :accepted
        assert_equal ai_cockpit_workflow_execution_url('own1', '42'), response.parsed_body['poll_url']
      end
    end

    # The session's user is the one Warden hands back, before any strategy runs, so a token sent along
    # leaves the CSRF check in place.
    test 'a request with a session keeps its CSRF check, with a token or without' do
      grant_ai_cockpit(@tester)
      own_n8n_account
      sign_in(@tester)

      with_forgery_protection do
        with_n8n_logins(apis) { patch(ai_cockpit_workflow_active_path('own1'), params: { active: true }.to_json, headers: bearer(access_token).merge('Content-Type' => 'application/json')) }

        assert_response :unprocessable_content
      end
    end

    test 'the tiles refuse a user without the permission with 403, so the token is not renewed in vain' do
      chats_only = DataCycleCore::User.find_by(email: 'guest@datacycle.at')
      grant(chats_only, 'openwebui_chat')

      with_n8n_logins(apis) { get(ai_cockpit_workflows_path, headers: bearer(access_token(chats_only))) }

      assert_response :forbidden

      grant(@tester, 'n8n_workflows')

      get_chats(access_token)

      assert_response :forbidden
    end

    # Api::V4::UsersController#create: with an API token the admin would set the password and get a
    # token for the account
    test 'the user creation takes the token through the user group alone, for an admin too, and hands over no credential' do
      email = "created_with_token_#{SecureRandom.hex(6)}@datacycle.at"
      params = { email:, givenName: 'Created', familyName: 'Portal' }

      post(api_v4_users_create_path, params:, headers: bearer(access_token))

      assert_response :forbidden

      grant(@tester, 'user_api_create_user')
      post(api_v4_users_create_path, params: params.merge(password: 'Chosen1Secret!'), headers: bearer(access_token))

      assert_response :unprocessable_content

      post(api_v4_users_create_path, params:, headers: bearer(access_token))

      assert_response :created
      assert_not response.parsed_body.key?('token')
    end

    # super_admin.yml's manage on :user_api, which system admins inherit, does not reach the group's subject
    test 'the user creation takes the token through the user group alone for super and system admins too' do
      super_admin = build_throwaway_user(role_id: DataCycleCore::Role.find_by!(name: 'super_admin').id)
      system_admin = DataCycleCore::User.find_by!(email: 'system_admin@datacycle.at')

      [super_admin, system_admin].each do |user|
        params = { email: "created_by_#{user.role.name}_#{SecureRandom.hex(6)}@datacycle.at", givenName: 'Created', familyName: 'Portal' }

        post(api_v4_users_create_path, params:, headers: bearer(access_token(user)))

        assert_response :forbidden, user.role.name

        grant(user, 'user_api_create_user')
        post(api_v4_users_create_path, params:, headers: bearer(access_token(user)))

        assert_response :created, user.role.name
      end
    end

    test 'the user creation takes the token where features.yml leaves the user API off' do
      enabled = DataCycleCore.features[:user_api][:enabled]
      DataCycleCore.features[:user_api][:enabled] = false
      DataCycleCore::Feature::UserApi.reload
      grant(@tester, 'user_api_create_user')

      post(api_v4_users_create_path, params: { email: 'user_api_off@datacycle.at', givenName: 'Off', familyName: 'Portal' }, headers: bearer(access_token))

      assert_response :created
    ensure
      DataCycleCore.features[:user_api][:enabled] = enabled
      DataCycleCore::Feature::UserApi.reload
    end

    test 'a tile whose service does not answer says so in JSON, the workflows tile with the way into n8n' do
      grant_ai_cockpit(@tester)

      get_chats(access_token, ->(_user) { raise DataCycleCore::OpenWebuiService::Error, 'Open WebUI is unreachable' })

      assert_response :service_unavailable
      assert_equal({ 'error' => 'unavailable' }, response.parsed_body)

      with_n8n_logins({}) { get(ai_cockpit_workflows_path, headers: bearer(access_token)) }

      assert_response :service_unavailable
      assert_equal({ 'error' => 'unavailable', 'url' => new_n8n_session_url }, response.parsed_body)
    end

    # mcp in the token's scopes does not help either: the application is registered without it.
    test 'neither the start page, nor the sign in to n8n, nor the API and its MCP mounts take the token' do
      grant_ai_cockpit(@tester)
      token = access_token(scopes: 'openid ai_cockpit mcp')
      endpoint = DataCycleCore::StoredFilter.create!(name: 'aiCockpit token test', user_id: @tester.id, api: true, parameters: [{ 'c' => 'd', 't' => 'template_names', 'v' => ['Event'] }])

      [ai_cockpit_path, new_n8n_session_path, n8n_session_path, api_v4_stored_filter_path(id: endpoint.id), api_v4_users_path].each do |path|
        get(path, headers: bearer(token))

        assert_response :unauthorized, path
      end

      jsonrpc_post('tools/list', {}, token:)

      assert_response :unauthorized
    end

    test 'a token without the scope, of an application registered without it, expired or of a locked user is refused' do
      grant_ai_cockpit(@tester)
      tokens = [
        access_token(application: @mcp_application, scopes: 'openid mcp'),
        access_token(application: @sign_in_application),
        access_token(expires_in: 60, created_at: 2.minutes.ago)
      ]

      tokens.each do |token|
        get_chats(token)

        assert_response :unauthorized
      end

      token = access_token
      @tester.lock_access!(send_instructions: false)
      get_chats(token)

      assert_response :unauthorized
    end

    test 'no tile takes the token while the ai_cockpit feature is disabled' do
      grant_ai_cockpit(@tester)
      token = access_token

      DataCycleCore::Feature::AiCockpit.stub(:enabled?, false) { get_chats(token) }

      assert_response :unauthorized
    end

    # The central instance keeps the token and renews it once it has expired, without the user.
    test 'a login carrying the scope comes with a refresh token, whose token the tiles take' do
      grant_ai_cockpit(@tester)
      tokens = exchange_code(scopes: 'ai_cockpit')

      post '/oauth/token', params: { grant_type: 'refresh_token', refresh_token: tokens['refresh_token'], client_id: @application.uid, client_secret: @secret }

      assert_response :success

      get_chats(response.parsed_body['access_token'])

      assert_response :success
      assert_predicate Doorkeeper::AccessToken.by_refresh_token(tokens['refresh_token']), :revoked?
    end

    test 'a login without the scope, or through an application registered without it, comes without a refresh token' do
      assert_nil exchange_code(scopes: 'profile')['refresh_token']
      assert_nil exchange_code(scopes: 'ai_cockpit', application: @sign_in_application, secret: @sign_in_secret)['refresh_token']
    end
  end
end
