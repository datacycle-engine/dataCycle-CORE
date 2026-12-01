# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # The requests mirror what n8n 2.45.4 takes and answers (public-api/v1/controllers/ in the n8n image).
  class N8nPublicApiTest < DataCycleCore::TestCases::ActiveSupportTestCase
    JSON_HEADERS = { 'Content-Type' => 'application/json' }.freeze
    KEY_HEADER = { 'X-N8N-API-KEY' => 'api-key' }.freeze

    def api(&)
      stubs = Faraday::Adapter::Test::Stubs.new(&)

      DataCycleCore::N8nPublicApi.new('api-key', connection: Faraday.new('http://n8n:5678/api/v1/') do |faraday|
        faraday.request :json
        faraday.response :json
        faraday.adapter :test, stubs
      end)
    end

    test 'workflows asks for the tagged ones of the project with the key, and leaves out archived ones' do
      n8n = api do |stub|
        stub.get('/api/v1/workflows', KEY_HEADER) do |env|
          assert_equal({ 'projectId' => 'project-1', 'tags' => 'aicockpit', 'excludePinnedData' => 'true', 'limit' => '250' }, env.params)
          [200, JSON_HEADERS, { data: [{ id: 'w1', isArchived: false }, { id: 'w2', isArchived: true }], nextCursor: nil }.to_json]
        end
      end

      assert_equal ['w1'], n8n.workflows('project-1', 'aicockpit').pluck('id')
    end

    test 'workflows without a tag asks for all of the project' do
      n8n = api do |stub|
        stub.get('/api/v1/workflows', KEY_HEADER) do |env|
          assert_equal({ 'projectId' => 'project-1', 'excludePinnedData' => 'true', 'limit' => '250' }, env.params)
          [200, JSON_HEADERS, { data: [{ id: 'w1', isArchived: false }], nextCursor: nil }.to_json]
        end
      end

      assert_equal ['w1'], n8n.workflows('project-1').pluck('id')
    end

    test 'workflow, the latest and the running executions' do
      n8n = api do |stub|
        stub.get('/api/v1/workflows/w1') { [200, JSON_HEADERS, { id: 'w1', description: 'Weekly' }.to_json] }
        stub.get('/api/v1/executions') do |env|
          data = env.params['status'] == 'running' ? [{ id: '3', status: 'running' }] : [{ id: '2', status: 'success' }]
          [200, JSON_HEADERS, { data: }.to_json]
        end
      end

      assert_equal 'Weekly', n8n.workflow('w1')['description']
      assert_equal '2', n8n.latest_execution('w1')['id']
      assert_equal ['3'], n8n.running_executions('project-1').pluck('id')
    end

    test 'execution_custom_data asks for the execution with its data, which alone carries what the workflow set' do
      n8n = api do |stub|
        stub.get('/api/v1/executions/41', KEY_HEADER) do |env|
          assert_equal({ 'includeData' => 'true' }, env.params)
          [200, JSON_HEADERS, { id: 41, data: { resultData: { runData: {} } }, customData: { resultUrl: 'https://example.com/drafts/1', resultLabel: 'Entwurf öffnen' } }.to_json]
        end
        stub.get('/api/v1/executions/42') { [200, JSON_HEADERS, { id: 42, data: {} }.to_json] }
      end

      assert_equal({ 'resultUrl' => 'https://example.com/drafts/1', 'resultLabel' => 'Entwurf öffnen' }, n8n.execution_custom_data('41'))
      assert_equal({}, n8n.execution_custom_data('42'))
    end

    # a stub answers only the query, body and headers it names, so the answers prove what was sent
    test 'update_workflow, save_draft, publish_workflow and unpublish_workflow send what they are given' do
      attributes = { name: 'Weekly', nodes: [] }
      n8n = api do |stub|
        stub.put('/api/v1/workflows/w1?publishIfActive=false', attributes.to_json, KEY_HEADER) { [200, JSON_HEADERS, '{"saved":"draft"}'] }
        stub.put('/api/v1/workflows/w1', attributes.to_json, KEY_HEADER) { [200, JSON_HEADERS, '{"saved":"published"}'] }
        stub.post('/api/v1/workflows/w1/publish', '{}', KEY_HEADER) { [200, JSON_HEADERS, '{"published":"latest"}'] }
        stub.post('/api/v1/workflows/w1/publish', { versionId: 'v1' }.to_json, KEY_HEADER) { [200, JSON_HEADERS, '{"published":"v1"}'] }
        stub.post('/api/v1/workflows/w1/unpublish', '{}', KEY_HEADER) { [200, JSON_HEADERS, '{}'] }
      end

      assert_equal({ 'saved' => 'published' }, n8n.update_workflow('w1', attributes))
      assert_equal({ 'saved' => 'draft' }, n8n.save_draft('w1', attributes))
      assert_equal({ 'published' => 'latest' }, n8n.publish_workflow('w1'))
      assert_equal({ 'published' => 'v1' }, n8n.publish_workflow('w1', version_id: 'v1'))
      assert_equal({}, n8n.unpublish_workflow('w1'))
    end

    test "a workflow's running execution and an execution by its id" do
      n8n = api do |stub|
        stub.get('/api/v1/executions') do |env|
          assert_equal({ 'workflowId' => 'w1', 'status' => 'running', 'limit' => '1' }, env.params)
          [200, JSON_HEADERS, { data: [{ id: '3', status: 'running' }] }.to_json]
        end
        stub.get('/api/v1/executions/3', KEY_HEADER) { [200, JSON_HEADERS, { id: '3', workflowId: 'w1', status: 'success' }.to_json] }
      end

      assert_equal '3', n8n.running_execution('w1')['id']
      assert_equal 'success', n8n.execution('3')['status']
    end

    test 'create_workflow, create_credential and update_credential send what they are given' do
      n8n = api do |stub|
        stub.post('/api/v1/workflows', { name: 'Starter', nodes: [] }.to_json, KEY_HEADER) { [200, JSON_HEADERS, { id: 'w9' }.to_json] }
        stub.post('/api/v1/credentials', { id: 'c9', name: 'Starter', type: 'httpHeaderAuth', data: { name: 'X-Secret', value: 's' } }.to_json, KEY_HEADER) { [200, JSON_HEADERS, { id: 'c9' }.to_json] }
        stub.patch('/api/v1/credentials/c9', { data: { name: 'X-Secret', value: 't' } }.to_json, KEY_HEADER) { [200, JSON_HEADERS, { id: 'c9' }.to_json] }
      end

      assert_equal 'w9', n8n.create_workflow({ name: 'Starter', nodes: [] })['id']
      assert_equal 'c9', n8n.create_credential({ id: 'c9', name: 'Starter', type: 'httpHeaderAuth', data: { name: 'X-Secret', value: 's' } })['id']
      assert_equal 'c9', n8n.update_credential('c9', { data: { name: 'X-Secret', value: 't' } })['id']
    end

    test 'a refused key, a workflow the key may not see and any other failure raise apart' do
      n8n = api do |stub|
        stub.get('/api/v1/workflows/refused') { [401, JSON_HEADERS, { message: 'Unauthorized' }.to_json] }
        stub.get('/api/v1/workflows/forbidden') { [403, JSON_HEADERS, { message: 'Forbidden' }.to_json] }
        stub.get('/api/v1/workflows/missing') { [404, JSON_HEADERS, { message: 'Not Found' }.to_json] }
        stub.get('/api/v1/workflows/broken') { [500, JSON_HEADERS, { message: 'Internal error' }.to_json] }
        stub.get('/api/v1/workflows/unreachable') { raise Faraday::ConnectionFailed, 'Connection refused' }
      end

      assert_raises(DataCycleCore::N8nPublicApi::Unauthorized) { n8n.workflow('refused') }
      assert_raises(DataCycleCore::N8nPublicApi::NotFound) { n8n.workflow('forbidden') }
      assert_raises(DataCycleCore::N8nPublicApi::NotFound) { n8n.workflow('missing') }
      error = assert_raises(DataCycleCore::N8nService::Error) { n8n.workflow('broken') }
      assert_equal 'n8n answered GET /api/v1/workflows/broken with 500: Internal error', error.message
      assert_raises(DataCycleCore::N8nService::Error) { n8n.workflow('unreachable') }
    end
  end
end
