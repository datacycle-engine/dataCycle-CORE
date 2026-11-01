# frozen_string_literal: true

module DataCycleCore
  # The workflow in an n8n login's personal project through which the AI cockpit's start page runs
  # the login's workflows (DataCycleCore::AiCockpitWorkflows#run): a webhook that runs the workflow it
  # is given as a sub-workflow, without waiting for it, and answers with the id of that execution.
  # There is one per n8n login, the instance owner's included, since n8n lets a workflow run only the
  # workflows of its own project (caller policy workflowsFromSameOwner, n8n 2.45.4).
  #
  # n8n serves the webhook to whoever knows its path, as nginx passes /n8n/webhook/ on without a sign
  # in, so it runs nothing without the secret in SECRET_HEADER. The path, the secret and the id of the
  # credential holding the secret derive from the project and secret_key_base, so dataCycle stores
  # none of them: it creates the starter on its first use and anew once n8n no longer knows its path -
  # deleted, archived or rebuilt in n8n - and publishes it again where it was merely unpublished. A
  # new secret_key_base leaves every login's starter behind and creates another one.
  class N8nStarter
    SECRET_HEADER = 'X-DataCycle-Starter-Secret'
    # n8n registers a webhook it publishes a moment later, and answers 404 until then
    REGISTRATION_TIMEOUT = 3.seconds
    REGISTRATION_POLL_INTERVAL = 0.25
    # the node whose output carries the id of the execution it began
    RUN_NODE = 'Run the workflow'

    # Runs the workflow through the project's starter, creating the starter where n8n does not know
    # it.
    #
    # @param api [DataCycleCore::N8nPublicApi] n8n's public API as the login whose personal project
    #   holds the starter
    # @param project_id [String] that project
    # @param workflow_id [String] a workflow of the same project
    # @return [String] the id of the execution the starter began
    # @raise [DataCycleCore::N8nService::Error] where n8n did not start the workflow
    def self.start(api, project_id, workflow_id, service: DataCycleCore::N8nService.new)
      new(api, project_id, service).start(workflow_id)
    end

    # @param api [DataCycleCore::N8nPublicApi]
    # @param project_id [String]
    # @param service [DataCycleCore::N8nService]
    def initialize(api, project_id, service)
      @api = api
      @project_id = project_id
      @service = service
    end

    # see .start
    def start(workflow_id)
      execution_id = start_through_webhook(workflow_id)
      return execution_id if execution_id

      install
      start_through_webhook(workflow_id, wait: REGISTRATION_TIMEOUT) || raise(DataCycleCore::N8nService::Error, "n8n has not registered the starter of project #{@project_id}")
    end

    private

    # @param wait [ActiveSupport::Duration] how long to call again while n8n does not know the webhook
    # @return [String, nil] the id of the execution, nil while n8n does not know the webhook
    # @raise [DataCycleCore::N8nService::Error] for any other answer than 202 with an execution id
    def start_through_webhook(workflow_id, wait: 0)
      give_up_at = Process.clock_gettime(Process::CLOCK_MONOTONIC) + wait.to_f

      loop do
        response = @service.call_webhook(webhook_path, { workflowId: workflow_id }, { SECRET_HEADER => secret })
        return execution_id_from(response) unless response.status == 404
        return if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= give_up_at

        sleep(REGISTRATION_POLL_INTERVAL)
      end
    end

    # Publishes the starter again where it was merely unpublished, leaves it as it is where it was
    # published a moment ago, and creates it otherwise. Two requests that both found n8n not knowing
    # the path would each create a starter: under the lock on the project, the second one finds the
    # starter the first created.
    def install
      DataCycleCore::ApplicationRecord.one_at_a_time(self.class.name, @project_id) do
        starter = @api.workflows(@project_id).find { |workflow| serves_webhook?(workflow) } || create
        @api.publish_workflow(starter['id']) if starter['activeVersionId'].nil?
      end
    end

    # whether the version n8n runs, or the draft of an unpublished workflow, has the starter's webhook
    def serves_webhook?(workflow)
      nodes = (workflow['activeVersionId'].present? && workflow.dig('activeVersion', 'nodes')) || workflow['nodes']
      Array.wrap(nodes).any? { |node| node['type'] == 'n8n-nodes-base.webhook' && node.dig('parameters', 'path') == webhook_path }
    end

    # @return [Hash] the starter, unpublished
    def create
      write_credential
      @api.create_workflow(workflow_attributes)
    end

    # The credential keeps its id when the starter goes, so that the next one takes it over rather
    # than leaving it behind, and gets the secret written anew, which the user may have changed.
    def write_credential
      @api.update_credential(credential_id, data: credential_data)
    rescue DataCycleCore::N8nPublicApi::NotFound
      @api.create_credential(id: credential_id, name: I18n.t('data_cycle_core.ai_cockpit.starter.name'), type: 'httpHeaderAuth', data: credential_data)
    end

    def credential_data
      { name: SECRET_HEADER, value: secret }
    end

    def execution_id_from(response)
      execution_id = response.body.try(:dig, 'executionId') if response.status == 202
      return execution_id.to_s if execution_id.present?

      raise DataCycleCore::N8nService::Error, "n8n answered the starter with #{response.status}: #{response.body.try(:dig, 'message') || response.body}"
    end

    # The starter as the user sees it in n8n, saying that dataCycle keeps it. The workflow it runs gets
    # the workflow id alone as its input, not the request with the secret among its headers, which n8n
    # would keep in every execution of that workflow. n8n keeps no record of the starter's successful
    # runs, only of the workflows it runs.
    def workflow_attributes
      name = I18n.t('data_cycle_core.ai_cockpit.starter.name')
      {
        name:,
        description: I18n.t('data_cycle_core.ai_cockpit.starter.description'),
        nodes: [
          {
            name: 'Webhook',
            type: 'n8n-nodes-base.webhook',
            typeVersion: 2,
            position: [0, 0],
            webhookId: SecureRandom.uuid,
            parameters: { httpMethod: 'POST', path: webhook_path, authentication: 'headerAuth', responseMode: 'responseNode', options: {} },
            credentials: { httpHeaderAuth: { id: credential_id, name: } }
          },
          {
            name: 'Keep the workflow id',
            type: 'n8n-nodes-base.set',
            typeVersion: 3.4,
            position: [220, 0],
            parameters: {
              mode: 'manual',
              assignments: { assignments: [{ id: SecureRandom.uuid, name: 'workflowId', value: '={{ $json.body.workflowId }}', type: 'string' }] },
              includeOtherFields: false,
              options: {}
            }
          },
          {
            name: RUN_NODE,
            type: 'n8n-nodes-base.executeWorkflow',
            typeVersion: 1.2,
            position: [440, 0],
            parameters: { source: 'database', workflowId: { __rl: true, mode: 'id', value: '={{ $json.workflowId }}' }, mode: 'each', options: { waitForSubWorkflow: false } }
          },
          {
            name: 'Respond with the execution',
            type: 'n8n-nodes-base.respondToWebhook',
            typeVersion: 1.1,
            position: [660, 0],
            parameters: { respondWith: 'json', responseBody: "={{ { executionId: $('#{RUN_NODE}').item.metadata.subExecution.executionId } }}", options: { responseCode: 202 } }
          },
          {
            name: 'Note',
            type: 'n8n-nodes-base.stickyNote',
            typeVersion: 1,
            position: [0, -220],
            parameters: { content: I18n.t('data_cycle_core.ai_cockpit.starter.note'), width: 860, height: 160 }
          }
        ],
        connections: {
          'Webhook' => { main: [[{ node: 'Keep the workflow id', type: 'main', index: 0 }]] },
          'Keep the workflow id' => { main: [[{ node: RUN_NODE, type: 'main', index: 0 }]] },
          RUN_NODE => { main: [[{ node: 'Respond with the execution', type: 'main', index: 0 }]] }
        },
        settings: { executionOrder: 'v1', saveDataSuccessExecution: 'none' }
      }
    end

    def webhook_path
      "datacycle-starter-#{derive('webhook_path').first(32)}"
    end

    def secret
      derive('secret')
    end

    # n8n takes an id of up to 16 letters, digits, - and _
    def credential_id
      derive('credential_id').first(16)
    end

    # @return [String] 64 hex digits, the same for the project as long as secret_key_base stays, and
    #   telling nothing of the other purposes' values or of another project's
    def derive(purpose)
      OpenSSL::HMAC.hexdigest('SHA256', Rails.application.key_generator.generate_key("DataCycleCore::N8nStarter##{purpose}"), @project_id)
    end
  end
end
