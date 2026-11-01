# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # The requests mirror what n8n 2.40.6 takes and answers (controllers/auth.controller.js,
  # invitation.controller.js, services/user.service.js and modules/mcp/ in the n8n image).
  class N8nServiceTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include DataCycleCore::N8nTestHelper

    JSON_HEADERS = { 'Content-Type' => 'application/json' }.freeze
    OWNER = DataCycleCore::N8nService::Session.new('owner-token')

    def session_headers(token)
      JSON_HEADERS.merge('Set-Cookie' => "n8n-auth=#{token}; Max-Age=604800; Path=/; HttpOnly; SameSite=Lax")
    end

    def service(&)
      stubs = Faraday::Adapter::Test::Stubs.new(&)

      DataCycleCore::N8nService.new(Faraday.new do |faraday|
        faraday.request :json
        faraday.response :json
        faraday.adapter :test, stubs
      end)
    end

    test 'sign_in returns the session n8n sets as its cookie' do
      token = n8n_token('n8n-user-id')
      n8n = service do |stub|
        stub.post('/rest/login', { emailOrLdapLoginId: 'jane@example.com', password: 'Secret123' }.to_json) do
          [200, session_headers(token), { data: { id: 'n8n-user-id' } }.to_json]
        end
      end

      session = n8n.sign_in('jane@example.com', 'Secret123')

      assert_equal [token, 'n8n-user-id'], [session.token, session.n8n_user_id]
      assert_in_delta 1.day.from_now, session.expires_at, 5.seconds
    end

    test 'sign_in fails on refused credentials, an unreachable n8n and a missing cookie' do
      refused = service { |stub| stub.post('/rest/login') { [401, JSON_HEADERS, { message: 'Wrong username or password' }.to_json] } }
      unreachable = service { |stub| stub.post('/rest/login') { raise Faraday::ConnectionFailed, 'Connection refused' } }
      cookieless = service { |stub| stub.post('/rest/login') { [200, JSON_HEADERS, { data: {} }.to_json] } }

      [refused, unreachable, cookieless].each do |n8n|
        assert_raises(DataCycleCore::N8nService::Error) { n8n.sign_in('jane@example.com', 'Secret123') }
      end
    end

    test 'invite asks as the owner and returns the token of the accept link' do
      n8n = service do |stub|
        stub.post('/rest/invitations', [{ email: 'jane@example.com', role: 'global:member' }].to_json, { 'Cookie' => 'n8n-auth=owner-token' }) do
          invited = { user: { id: 'n8n-user-id', email: 'jane@example.com', emailSent: false, inviteAcceptUrl: 'https://dc.example.com/n8n/signup?token=invitation-token' }, error: '' }
          [200, JSON_HEADERS, { data: [invited] }.to_json]
        end
      end

      assert_equal 'invitation-token', n8n.invite(OWNER, 'jane@example.com')
    end

    # n8n creates shells only for unknown emails and re-invites pending ones; an active account is
    # left out of the answer.
    test 'invite fails for an email whose n8n account is active already' do
      n8n = service { |stub| stub.post('/rest/invitations') { [200, JSON_HEADERS, { data: [] }.to_json] } }

      assert_raises(DataCycleCore::N8nService::Error) { n8n.invite(OWNER, 'jane@example.com') }
    end

    test 'accept_invitation sets the password and returns the first session of the new user' do
      token = n8n_token('n8n-user-id')
      n8n = service do |stub|
        stub.post('/rest/invitations/accept', { token: 'invitation-token', firstName: 'Jane', lastName: 'Doe', password: 'Secret123' }.to_json) do
          [200, session_headers(token), { data: { id: 'n8n-user-id' } }.to_json]
        end
      end

      session = n8n.accept_invitation('invitation-token', first_name: 'Jane', last_name: 'Doe', password: 'Secret123')

      assert_equal 'n8n-user-id', session.n8n_user_id
    end

    test 'rotate_mcp_api_key asks as the user and returns the key n8n creates' do
      n8n = service do |stub|
        stub.post('/rest/mcp/api-key/rotate', {}.to_json, { 'Cookie' => 'n8n-auth=user-token' }) do
          [200, JSON_HEADERS, { data: { id: 'key-id', label: 'MCP Server API Key', apiKey: 'mcp-key', audience: 'mcp-server-api' } }.to_json]
        end
      end

      assert_equal 'mcp-key', n8n.rotate_mcp_api_key(DataCycleCore::N8nService::Session.new('user-token'))
    end

    test 'rotate_mcp_api_key fails when n8n answers without a key' do
      n8n = service { |stub| stub.post('/rest/mcp/api-key/rotate') { [200, JSON_HEADERS, { data: {} }.to_json] } }

      assert_raises(DataCycleCore::N8nService::Error) { n8n.rotate_mcp_api_key(DataCycleCore::N8nService::Session.new('user-token')) }
    end

    # n8n takes a label once per user, and an owner's list holds everyone's keys
    test 'replace_api_key deletes the own keys of the label, then asks for a key that never expires, with the scopes it is given' do
      session = DataCycleCore::N8nService::Session.new(n8n_token('n8n-user-id'))
      cookie = { 'Cookie' => "n8n-auth=#{session.token}" }
      deleted = []
      n8n = service do |stub|
        stub.get('/rest/api-keys', cookie) do |env|
          assert_equal({ 'ownership' => 'mine', 'label' => 'dataCycle aiCockpit' }, env.params)
          keys = [
            { id: 'ours', label: 'dataCycle aiCockpit', userId: 'n8n-user-id' },
            { id: 'similar', label: 'dataCycle aiCockpit (old)', userId: 'n8n-user-id' },
            { id: 'someone-elses', label: 'dataCycle aiCockpit', userId: 'other-n8n-id' }
          ]
          [200, JSON_HEADERS, { data: { items: keys, counts: {} } }.to_json]
        end
        stub.delete('/rest/api-keys/ours', cookie) do
          deleted << 'ours'
          [200, JSON_HEADERS, { data: { success: true } }.to_json]
        end
        stub.post('/rest/api-keys', { label: 'dataCycle aiCockpit', scopes: ['workflow:read'], expiresAt: nil }.to_json, cookie) do
          [200, JSON_HEADERS, { data: { id: 'key-id', label: 'dataCycle aiCockpit', apiKey: '******ab12', rawApiKey: 'api-key', expiresAt: nil } }.to_json]
        end
      end

      assert_equal 'api-key', n8n.replace_api_key(session, label: 'dataCycle aiCockpit', scopes: ['workflow:read'])
      assert_equal ['ours'], deleted
    end

    test 'replace_api_key fails on a scope beyond the role and on an answer without a key' do
      session = DataCycleCore::N8nService::Session.new(n8n_token('n8n-user-id'))
      none = ->(stub) { stub.get('/rest/api-keys') { [200, JSON_HEADERS, { data: { items: [] } }.to_json] } }
      refused = service do |stub|
        none.call(stub)
        stub.post('/rest/api-keys') { [400, JSON_HEADERS, { message: 'Invalid scopes for user role' }.to_json] }
      end
      keyless = service do |stub|
        none.call(stub)
        stub.post('/rest/api-keys') { [200, JSON_HEADERS, { data: {} }.to_json] }
      end

      [refused, keyless].each do |n8n|
        assert_raises(DataCycleCore::N8nService::Error) { n8n.replace_api_key(session, label: 'dataCycle aiCockpit', scopes: ['user:list']) }
      end
    end

    test 'personal_project_id asks as the user' do
      n8n = service do |stub|
        stub.get('/rest/projects/personal', { 'Cookie' => 'n8n-auth=user-token' }) do
          [200, JSON_HEADERS, { data: { id: 'project-1', type: 'personal', name: 'Jane Doe <jane@example.com>' } }.to_json]
        end
      end

      assert_equal 'project-1', n8n.personal_project_id(DataCycleCore::N8nService::Session.new('user-token'))
    end

    # n8n answers a stateless MCP request with a server-sent event, which the client has to get as it came
    test 'call_mcp passes the request on with the key and returns the answer unparsed' do
      request = { jsonrpc: '2.0', method: 'tools/list', id: 1 }.to_json
      event = "event: message\ndata: {\"result\":{\"tools\":[]},\"jsonrpc\":\"2.0\",\"id\":1}\n\n"
      stubs = Faraday::Adapter::Test::Stubs.new do |stub|
        stub.post('/mcp-server/http', request, { 'Authorization' => 'Bearer mcp-key', 'Accept' => 'application/json, text/event-stream' }) do
          [200, { 'Content-Type' => 'text/event-stream' }, event]
        end
      end
      n8n = DataCycleCore::N8nService.new(mcp_connection: Faraday.new { |faraday| faraday.adapter(:test, stubs) })

      response = n8n.call_mcp('mcp-key', :post, request, { 'Accept' => 'application/json, text/event-stream' })

      assert_equal [200, 'text/event-stream', event], [response.status, response.headers['Content-Type'], response.body]
    end

    test 'call_webhook posts to the production webhook and returns the answer, whatever its status' do
      n8n = service do |stub|
        stub.post('/webhook/datacycle-starter-1', { workflowId: 'w1' }.to_json, { 'X-Secret' => 's' }) { [202, JSON_HEADERS, { executionId: '7' }.to_json] }
        stub.post('/webhook/unknown') { [404, JSON_HEADERS, { code: 404, message: 'The requested webhook "POST unknown" is not registered.' }.to_json] }
        stub.post('/webhook/unreachable') { raise Faraday::ConnectionFailed, 'Connection refused' }
      end

      response = n8n.call_webhook('datacycle-starter-1', { workflowId: 'w1' }, { 'X-Secret' => 's' })

      assert_equal [202, { 'executionId' => '7' }], [response.status, response.body]
      assert_equal 404, n8n.call_webhook('unknown', {}, {}).status
      assert_raises(DataCycleCore::N8nService::Error) { n8n.call_webhook('unreachable', {}, {}) }
    end

    test 'call_mcp fails on an unreachable n8n' do
      stubs = Faraday::Adapter::Test::Stubs.new { |stub| stub.post('/mcp-server/http') { raise Faraday::ConnectionFailed, 'Connection refused' } }
      n8n = DataCycleCore::N8nService.new(mcp_connection: Faraday.new { |faraday| faraday.adapter(:test, stubs) })

      assert_raises(DataCycleCore::N8nService::Error) { n8n.call_mcp('mcp-key', :post, '{}', {}) }
    end
  end
end
