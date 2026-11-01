# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # How dataCycle sets up the starter of an n8n login's project and runs workflows through it
  # (N8nStarter), against fakes that answer the way n8n 2.45.4 did in a test container.
  class N8nStarterTest < DataCycleCore::TestCases::ActiveSupportTestCase
    PROJECT_ID = 'project-jane'

    # n8n's public API as the login of PROJECT_ID, with the project's workflows and credentials by id
    class FakeApi
      attr_reader :calls, :workflows_by_id, :credentials

      def initialize
        @calls = []
        @workflows_by_id = {}
        @credentials = {}
        @ids = 0
      end

      def workflows(project_id, tag = nil)
        return [] unless project_id == PROJECT_ID && tag.nil?

        @workflows_by_id.values.reject { |workflow| workflow['isArchived'] }
      end

      def update_credential(id, attributes)
        @calls << [:update_credential, id, attributes]
        raise DataCycleCore::N8nPublicApi::NotFound, "no credential #{id}" unless @credentials.key?(id)

        @credentials[id] = @credentials[id].merge(attributes)
      end

      def create_credential(attributes)
        @calls << [:create_credential, attributes]
        @credentials[attributes.fetch(:id)] = attributes.deep_dup
      end

      def create_workflow(attributes)
        @calls << [:create_workflow, attributes]
        id = "starter-#{@ids += 1}"
        @workflows_by_id[id] = attributes.deep_stringify_keys.merge('id' => id, 'isArchived' => false, 'activeVersionId' => nil)
      end

      def publish_workflow(id)
        @calls << [:publish_workflow, id]
        @workflows_by_id[id].merge!('activeVersionId' => "version-#{@ids += 1}", 'activeVersion' => { 'nodes' => @workflows_by_id[id]['nodes'] })
      end
    end

    # n8n's webhooks: 404 for a path no published workflow serves, and for the first calls after a
    # publish while n8n has not registered it yet; 403 for a secret other than the one in the
    # credential the webhook node names
    class FakeWebhooks
      Response = Struct.new(:status, :body)

      attr_reader :calls

      # @param answer [Array(Integer, Object)] status and body of a registered starter's answer
      def initialize(api, answer: [202, { 'executionId' => 7 }], unregistered_calls: 0)
        @api = api
        @answer = answer
        @unregistered_calls = unregistered_calls
        @calls = []
      end

      def call_webhook(path, body, headers)
        @calls << [path, body, headers]
        webhook = registered_webhook(path)
        return Response.new(404, { 'message' => "The requested webhook \"POST #{path}\" is not registered." }) if webhook.nil?

        credential = @api.credentials[webhook.dig('credentials', 'httpHeaderAuth', 'id')]
        return Response.new(403, 'Authorization data is wrong!') unless headers[credential.dig(:data, :name)] == credential.dig(:data, :value)

        Response.new(*@answer)
      end

      private

      def registered_webhook(path)
        webhook = @api.workflows_by_id.values.filter_map { |workflow|
          next if workflow['activeVersionId'].nil? || workflow['isArchived']

          workflow.dig('activeVersion', 'nodes').find { |node| node.dig('parameters', 'path') == path }
        }.first
        webhook unless webhook.nil? || (@unregistered_calls -= 1) >= 0
      end
    end

    setup do
      @api = FakeApi.new
    end

    def start(webhooks = FakeWebhooks.new(@api))
      DataCycleCore::N8nStarter.start(@api, PROJECT_ID, 'w1', service: webhooks)
    end

    # @return [Array<String>] the starter's webhook path, secret and credential id
    def derived(project_id = PROJECT_ID)
      starter = DataCycleCore::N8nStarter.new(@api, project_id, nil)
      [:webhook_path, :secret, :credential_id].map { |value| starter.send(value) }
    end

    test "the first start creates the starter in the login's project and returns the execution it began" do
      webhooks = FakeWebhooks.new(@api)

      assert_equal '7', start(webhooks)

      path, secret, credential_id = derived

      assert_equal [:update_credential, :create_credential, :create_workflow, :publish_workflow], @api.calls.map(&:first)
      assert_equal({ id: credential_id, name: 'aiCockpit-Starter (dataCycle)', type: 'httpHeaderAuth', data: { name: 'X-DataCycle-Starter-Secret', value: secret } }, @api.calls.second.last)
      # one call before the starter is there, one after
      assert_equal [[path, { workflowId: 'w1' }, { 'X-DataCycle-Starter-Secret' => secret }]] * 2, webhooks.calls

      workflow = @api.workflows_by_id.values.sole
      webhook, keep, run, respond = workflow['nodes'].first(4)

      assert_equal [path, 'headerAuth', 'responseNode'], webhook['parameters'].values_at('path', 'authentication', 'responseMode')
      assert_equal credential_id, webhook.dig('credentials', 'httpHeaderAuth', 'id')
      # the workflow it runs gets the workflow id, not the request with the secret among its headers
      assert_equal [false, ['workflowId']], [keep.dig('parameters', 'includeOtherFields'), keep.dig('parameters', 'assignments', 'assignments').pluck('name')]
      assert_equal [workflow.dig('connections', 'Webhook', 'main', 0, 0, 'node'), workflow.dig('connections', keep['name'], 'main', 0, 0, 'node')], [keep['name'], run['name']]
      assert_equal ['={{ $json.workflowId }}', false, 'each'], [run.dig('parameters', 'workflowId', 'value'), run.dig('parameters', 'options', 'waitForSubWorkflow'), run.dig('parameters', 'mode')]
      assert_includes respond.dig('parameters', 'responseBody'), "$('#{run['name']}').item.metadata.subExecution.executionId"
      assert_includes workflow['description'], 'dataCycle'
      assert_equal 'none', workflow.dig('settings', 'saveDataSuccessExecution')
    end

    # what takes the place of a stored starter: every request finds the same one
    test "path, secret and credential id are the project's own, and none tells another" do
      path, secret, credential_id = derived
      rotated = Rails.application.stub(:key_generator, ActiveSupport::KeyGenerator.new('another secret_key_base')) { derived }

      assert_equal [path, secret, credential_id], derived
      assert_match(/\Adatacycle-starter-\h{32}\z/, path)
      assert_match(/\A\h{16}\z/, credential_id)
      assert_equal 3, [path.delete_prefix('datacycle-starter-'), secret, credential_id].map { |value| value.first(16) }.uniq.size
      assert_empty derived & derived('project-john')
      assert_empty derived & rotated
    end

    test 'a later start calls the starter alone' do
      start
      @api.calls.clear

      assert_equal '7', start

      assert_empty @api.calls
    end

    test 'a starter that was unpublished in n8n is published again' do
      start
      starter = @api.workflows_by_id.values.sole
      starter['activeVersionId'] = nil
      @api.calls.clear

      assert_equal '7', start

      assert_equal [[:publish_workflow, starter['id']]], @api.calls
    end

    test 'a starter deleted, archived or rebuilt in n8n is created anew, and takes over its credential with the secret written anew' do
      start
      _path, secret, credential_id = derived

      ['deleted', 'archived', 'rebuilt'].each do |change|
        before = @api.workflows_by_id.values.last
        case change
        when 'deleted' then @api.workflows_by_id.delete(before['id'])
        when 'archived' then before['isArchived'] = true
        when 'rebuilt' then before['activeVersion']['nodes'].first['parameters']['path'] = 'another-path'
        end
        @api.credentials[credential_id][:data] = { name: 'X-DataCycle-Starter-Secret', value: 'changed by the user' }
        @api.calls.clear

        assert_equal '7', start, change

        assert_equal [[:update_credential, credential_id, { data: { name: 'X-DataCycle-Starter-Secret', value: secret } }], :create_workflow, :publish_workflow], @api.calls.map { |call| call.first == :update_credential ? call : call.first }, change
        assert_equal [credential_id], @api.credentials.keys, change
        assert_not_equal before['id'], @api.workflows_by_id.values.last['id'], change
      end
    end

    test 'a starter n8n registers a moment after it is published is called until it answers' do
      webhooks = FakeWebhooks.new(@api, unregistered_calls: 2)

      assert_equal '7', start(webhooks)

      # one call before the starter is there, three after
      assert_equal 4, webhooks.calls.size
      assert_equal 4, @api.calls.size
    end

    test 'any other answer than 202 with an execution fails, and leaves the starter as it is' do
      start
      @api.calls.clear

      [[500, { 'message' => 'Error in workflow' }], [202, { 'accepted' => true }]].each do |answer|
        error = assert_raises(DataCycleCore::N8nService::Error) { start(FakeWebhooks.new(@api, answer:)) }
        assert_match(/n8n answered the starter with #{answer.first}/, error.message)
      end
      @api.credentials.each_value { |credential| credential[:data] = { name: 'X-DataCycle-Starter-Secret', value: 'changed by the user' } }
      error = assert_raises(DataCycleCore::N8nService::Error) { start }
      assert_match(/n8n answered the starter with 403/, error.message)
      assert_empty @api.calls
    end

    test 'a starter another request has created meanwhile is left as it is, under the lock on the project' do
      start
      @api.calls.clear
      locks = []
      one_at_a_time = lambda do |*lock, &block|
        locks << lock
        block.call
      end

      DataCycleCore::ApplicationRecord.stub(:one_at_a_time, one_at_a_time) do
        DataCycleCore::N8nStarter.new(@api, PROJECT_ID, nil).send(:install)
      end

      assert_equal [['DataCycleCore::N8nStarter', PROJECT_ID]], locks
      assert_empty @api.calls
    end
  end
end
