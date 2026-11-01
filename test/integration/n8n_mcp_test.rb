# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Open WebUI's tool server for a user's own n8n workflows (DataCycleCore::N8nMcpController), called
  # with the login token Open WebUI forwards (tool server auth type system_oauth).
  class N8nMcpTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    include DataCycleCore::AiCockpitTestHelper

    REDIRECT_URI = 'https://ai.example.com/oauth/oidc/callback'
    # how n8n's stateless MCP server answers
    EVENT = "event: message\ndata: {\"result\":{\"tools\":[]},\"jsonrpc\":\"2.0\",\"id\":1}\n\n"

    before(:all) do
      @application = Doorkeeper::Application.create!(name: 'n8n MCP test client', redirect_uri: REDIRECT_URI, scopes: 'openid mcp')
      @tester = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
      grant_ai_cockpit(@tester)
    end

    # the login token Open WebUI forwards
    def open_webui_token(user)
      Doorkeeper::AccessToken.create!(application: @application, resource_owner_id: user.id, scopes: 'openid mcp', expires_in: 7200).plaintext_token
    end

    # Host: beside config.hosts, the transport of the toolless server admits loopback hosts only
    def mcp_post(method, user:, params: {}, headers: {})
      post n8n_mcp_path, params: { jsonrpc: '2.0', method:, params:, id: 1 }, as: :json, headers: {
        'Accept' => 'application/json, text/event-stream', 'Host' => 'localhost', 'Authorization' => "Bearer #{open_webui_token(user)}", **headers
      }
    end

    def own_account(user)
      DataCycleCore::N8nAccount.create!(user:, n8n_user_id: 'n8n-user-id', email: user.email, password: 'Stored1Secret', mcp_api_key: 'stored-key')
    end

    def system_admin
      DataCycleCore::User.find_or_create_by!(email: 'n8n-system-admin@datacycle.at') do |user|
        user.given_name = 'System'
        user.password = 'Zx91KQp420aBvT7Lm'
        user.confirmed_at = 1.day.ago
        user.providers = { 'pixelpoint_aad_v2' => 'test-system-admin' }
        user.role = DataCycleCore::Role.find_by(name: 'system_admin')
      end
    end

    # @param stubs [Faraday::Adapter::Test::Stubs] what n8n's MCP server answers
    def with_n8n(stubs, &)
      DataCycleCore::N8nService.stub(:new, DataCycleCore::N8nService.new(mcp_connection: Faraday.new { |faraday| faraday.adapter(:test, stubs) }), &)
    end

    def without_n8n(&)
      DataCycleCore::N8nService.stub(:new, ->(*) { flunk('n8n was asked') }, &)
    end

    # @param calls [Array] receives the params of every request that reaches n8n
    # @return [Faraday::Adapter::Test::Stubs] an n8n that answers each request
    def recording_n8n(calls)
      Faraday::Adapter::Test::Stubs.new do |stub|
        stub.post('/mcp-server/http') do |env|
          calls << JSON.parse(env.request_body)['params']
          [200, { 'Content-Type' => 'text/event-stream' }, EVENT]
        end
      end
    end

    def assert_refused_for_the_model(reason)
      assert_response :forbidden
      assert_equal [1, -32_602], [response.parsed_body['id'], response.parsed_body.dig('error', 'code')]
      assert_includes response.parsed_body.dig('error', 'message'), reason
    end

    test 'the request goes on to n8n with the n8n key of the user, and the answer comes back as it is' do
      own_account(@tester)
      n8n_request = nil
      stubs = Faraday::Adapter::Test::Stubs.new do |stub|
        stub.post('/mcp-server/http') do |env|
          n8n_request = env
          [200, { 'Content-Type' => 'text/event-stream' }, EVENT]
        end
      end

      with_n8n(stubs) { mcp_post('tools/list', user: @tester, headers: { 'MCP-Protocol-Version' => '2025-06-18' }) }

      assert_response :success
      assert_equal [EVENT, 'text/event-stream'], [response.body, response.media_type]
      assert_equal({ 'jsonrpc' => '2.0', 'method' => 'tools/list', 'params' => {}, 'id' => 1 }, JSON.parse(n8n_request.request_body))
      forwarded = ['Authorization', 'MCP-Protocol-Version', 'Accept'].map { |name| n8n_request.request_headers[name] }

      assert_equal ['Bearer stored-key', '2025-06-18', 'application/json, text/event-stream'], forwarded
    end

    test 'the headers of MCP 2026-07-28 that name the method and the tool go on to n8n' do
      own_account(@tester)
      n8n_request = nil
      stubs = Faraday::Adapter::Test::Stubs.new do |stub|
        stub.post('/mcp-server/http') do |env|
          n8n_request = env
          [200, { 'Content-Type' => 'text/event-stream' }, EVENT]
        end
      end
      headers = { 'MCP-Protocol-Version' => '2026-07-28', 'Mcp-Method' => 'tools/call', 'Mcp-Name' => 'execute_workflow' }

      with_n8n(stubs) { mcp_post('tools/call', user: @tester, params: { name: 'execute_workflow', arguments: { executionMode: 'production' } }, headers:) }

      assert_response :success
      assert_equal(headers.values, headers.keys.map { |name| n8n_request.request_headers[name] })
    end

    test 'users without an n8n account of their own get a server without tools' do
      grant_ai_cockpit(system_admin)
      own_account(system_admin)

      [DataCycleCore::User.find_by(email: 'guest@datacycle.at'), @tester, system_admin].each do |user|
        without_n8n { mcp_post('tools/list', user:) }

        assert_response :success
        assert_equal [], response.parsed_body.dig('result', 'tools')
      end
    end

    test 'an unreachable n8n is answered with 502' do
      own_account(@tester)
      stubs = Faraday::Adapter::Test::Stubs.new { |stub| stub.post('/mcp-server/http') { raise Faraday::ConnectionFailed, 'Connection refused' } }

      with_n8n(stubs) { mcp_post('tools/list', user: @tester) }

      assert_response :bad_gateway
    end

    test 'a request from a browser is refused' do
      own_account(@tester)

      without_n8n { mcp_post('tools/list', user: @tester, headers: { 'Origin' => 'https://elsewhere.example.com' }) }

      assert_response :forbidden
    end

    test 'a chat builds and changes workflows, but publishes, archives and tests none' do
      own_account(@tester)
      calls = []
      stubs = recording_n8n(calls)
      building = [
        'create_workflow_from_code', 'update_workflow', 'search_nodes', 'get_node_types', 'get_workflow_sdk_reference',
        'get_workflow_best_practices', 'explore_node_resources', 'validate_workflow', 'validate_node_config'
      ]
      refused = ['publish_workflow', 'unpublish_workflow', 'archive_workflow', 'restore_workflow_version', 'test_workflow', 'call_agent'].map do |name|
        with_n8n(stubs) { mcp_post('tools/call', user: @tester, params: { name:, arguments: {} }) }
        response.status
      end

      with_n8n(stubs) { building.each { |name| mcp_post('tools/call', user: @tester, params: { name:, arguments: {} }) } }

      assert_equal [403] * 6, refused
      assert_equal building, calls.pluck('name')
    end

    test 'a chat runs only the published version of a workflow, and its model learns why' do
      own_account(@tester)
      calls = []
      stubs = recording_n8n(calls)

      [{ executionMode: 'manual' }, { workflowId: 'w1' }, 'production'].each do |arguments|
        with_n8n(stubs) { mcp_post('tools/call', user: @tester, params: { name: 'execute_workflow', arguments: }) }

        assert_refused_for_the_model('executionMode "production"')
      end

      with_n8n(stubs) { mcp_post('tools/call', user: @tester, params: { name: 'execute_workflow', arguments: { workflowId: 'w1', executionMode: 'production' } }) }

      assert_response :success
      assert_equal [{ 'workflowId' => 'w1', 'executionMode' => 'production' }], calls.pluck('arguments')
    end

    test 'a chat runs no workflow through its chat trigger, whose sub-workflows would run in their drafts' do
      own_account(@tester)
      calls = []
      stubs = recording_n8n(calls)
      run = { workflowId: 'w1', executionMode: 'production', triggerNodeName: 'Chat' }

      with_n8n(stubs) { mcp_post('tools/call', user: @tester, params: { name: 'execute_workflow', arguments: run.merge(inputs: { chatInput: 'hi' }) }) }

      assert_refused_for_the_model('webhook, form or schedule trigger')

      with_n8n(stubs) { mcp_post('tools/call', user: @tester, params: { name: 'execute_workflow', arguments: run.merge(triggerNodeName: 'Webhook', inputs: { webhookData: {} }) }) }

      assert_response :success
      assert_equal([{ 'webhookData' => {} }], calls.map { |params| params.dig('arguments', 'inputs') })
    end

    test "a chat changes a workflow's nodes, but not its settings, which a published workflow would run with at once" do
      own_account(@tester)
      calls = []
      stubs = recording_n8n(calls)
      node_change = { type: 'setNodeParameter', nodeName: 'Set', path: '/value', value: 1 }
      settings_change = { type: 'setWorkflowSettings', settings: { callerPolicy: 'any' } }

      with_n8n(stubs) { mcp_post('tools/call', user: @tester, params: { name: 'update_workflow', arguments: { workflowId: 'w1', operations: [node_change, settings_change] } }) }

      assert_refused_for_the_model('setWorkflowSettings')

      with_n8n(stubs) { mcp_post('tools/call', user: @tester, params: { name: 'update_workflow', arguments: { workflowId: 'w1', operations: [node_change] } }) }

      assert_response :success
      assert_equal([['setNodeParameter']], calls.map { |params| params.dig('arguments', 'operations').pluck('type') })
    end

    test 'a batch with another tool, or a body dataCycle cannot read, is refused without n8n' do
      own_account(@tester)
      headers = { 'Host' => 'localhost', 'Authorization' => "Bearer #{open_webui_token(@tester)}" }
      batch = ['search_workflows', 'publish_workflow'].map.with_index { |name, id| { jsonrpc: '2.0', method: 'tools/call', params: { name: }, id: } }

      without_n8n do
        post n8n_mcp_path, params: batch.to_json, headers: headers.merge('Content-Type' => 'application/json')

        assert_response :forbidden

        post n8n_mcp_path, params: '{"method": "tools/call"', headers: headers.merge('Content-Type' => 'text/plain')

        assert_response :forbidden
      end
    end

    test 'a HEAD request is answered with 405, without n8n' do
      own_account(@tester)

      without_n8n { head n8n_mcp_path, headers: { 'Host' => 'localhost', 'Authorization' => "Bearer #{open_webui_token(@tester)}" } }

      assert_response :method_not_allowed
    end

    test 'a request without a token is refused' do
      post n8n_mcp_path, params: { jsonrpc: '2.0', method: 'tools/list', params: {}, id: 1 }, as: :json, headers: { 'Host' => 'localhost' }

      assert_response :unauthorized
    end

    test "neither a user's API token nor the session reaches n8n" do
      own_account(@tester)
      @tester.update_access_token!
      sign_in @tester

      without_n8n do
        post n8n_mcp_path(token: @tester.access_token), params: { jsonrpc: '2.0', method: 'tools/list', params: {}, id: 1 }, as: :json, headers: {
          'Host' => 'localhost', 'Authorization' => "Bearer #{@tester.access_token}"
        }
      end

      assert_response :unauthorized
    end
  end
end
