# frozen_string_literal: true

module DataCycleCore
  # n8n's public API below /api/v1, as the n8n login a key belongs to (DataCycleCore::N8nPublicApiKey):
  # the workflows and executions the AI cockpit's start page reads, switches and runs
  # (DataCycleCore::AiCockpitWorkflows), and the starter it runs them with
  # (DataCycleCore::N8nStarter). A key of the instance owner sees every workflow of the
  # instance, a member's key those of the member's own project only.
  class N8nPublicApi
    # n8n refused the key, e.g. after it was deleted in n8n's API settings
    class Unauthorized < DataCycleCore::N8nService::Error; end
    # the workflow does not exist, or the key's login may not see it
    class NotFound < DataCycleCore::N8nService::Error; end

    # the most n8n returns in one page
    PAGE_SIZE = 250

    # @param api_key [String]
    # @param connection [Faraday::Connection] n8n's public API as reached from inside the docker network
    def initialize(api_key, connection: nil)
      @api_key = api_key
      @connection = connection || Faraday.new("#{DataCycleCore::Feature::AiCockpit.n8n_internal_url}/api/v1/", request: { timeout: 5 }) do |faraday|
        faraday.request :json
        faraday.response :json
      end
    end

    # @param project_id [String]
    # @param tag [String, nil] nil for all of the project's workflows
    # @return [Array<Hash>] the project's workflows with the tag, each with its nodes and those of the
    #   published version (activeVersion) but without its description, archived ones left out
    def workflows(project_id, tag = nil)
      request(:get, 'workflows', { projectId: project_id, tags: tag, excludePinnedData: true, limit: PAGE_SIZE }.compact)
        .fetch('data')
        .reject { |workflow| workflow['isArchived'] }
    end

    # @return [Hash] the workflow with its description, which #workflows leaves out
    def workflow(id)
      request(:get, "workflows/#{ERB::Util.url_encode(id)}", excludePinnedData: true)
    end

    # n8n leaves out the executions running at the moment unless they are asked for by their status
    # (executions.public.controller.js, excludeRunning), see #running_executions.
    #
    # @return [Hash, nil] the workflow's latest execution that is not running, nil before the first
    def latest_execution(workflow_id)
      request(:get, 'executions', workflowId: workflow_id, limit: 1).fetch('data').first
    end

    # @return [Array<Hash>] the executions running in the project, the latest first
    def running_executions(project_id)
      request(:get, 'executions', projectId: project_id, status: 'running', limit: PAGE_SIZE).fetch('data')
    end

    # @return [Hash, nil] the workflow's latest execution running at the moment
    def running_execution(workflow_id)
      request(:get, 'executions', workflowId: workflow_id, status: 'running', limit: 1).fetch('data').first
    end

    # @return [Hash] the execution, running or not, with its workflowId and status
    def execution(id)
      request(:get, "executions/#{ERB::Util.url_encode(id)}", {})
    end

    # What the execution's workflow set with $execution.customData.set(key, value), e.g. a resultUrl
    # (AiCockpitWorkflows::Card.result_from). n8n hands it out only along with the execution's data
    # (includeData), so the answer carries the run's data as well.
    #
    # @return [Hash{String => String}] empty where the workflow set nothing
    def execution_custom_data(id)
      request(:get, "executions/#{ERB::Util.url_encode(id)}", includeData: true)['customData'] || {}
    end

    # Creates a workflow in the login's personal project.
    #
    # @param attributes [Hash] name, description, nodes, connections and settings
    # @return [Hash] the workflow with its id
    def create_workflow(attributes)
      request(:post, 'workflows', attributes)
    end

    # Creates a credential in the login's personal project. n8n never shows its data again.
    #
    # @param attributes [Hash] name, type and data, e.g. type httpHeaderAuth with data name and value,
    #   and the id n8n gives it, generated unless given
    # @return [Hash] the credential with its id
    def create_credential(attributes)
      request(:post, 'credentials', attributes)
    end

    # @param attributes [Hash] e.g. data, which replaces the credential's data as a whole
    def update_credential(id, attributes)
      request(:patch, "credentials/#{ERB::Util.url_encode(id)}", attributes)
    end

    # Saves the workflow. n8n publishes the saved version at once if the workflow is published.
    #
    # @param attributes [Hash] name, nodes, connections, nodeGroups, settings and staticData as
    #   #workflow returns them
    def update_workflow(id, attributes)
      request(:put, "workflows/#{ERB::Util.url_encode(id)}", attributes)
    end

    # Saves the workflow as a draft, while the published version stays live (publishIfActive).
    #
    # @param attributes [Hash] as #update_workflow takes them
    def save_draft(id, attributes)
      request(:put, "workflows/#{ERB::Util.url_encode(id)}?publishIfActive=false", attributes)
    end

    # @param version_id [String, nil] the version to publish, e.g. one #unpublish_workflow took
    #   offline; n8n publishes the latest without it
    def publish_workflow(id, version_id: nil)
      request(:post, "workflows/#{ERB::Util.url_encode(id)}/publish", { versionId: version_id }.compact)
    end

    # Takes the workflow's published version offline; its versions stay.
    def unpublish_workflow(id)
      request(:post, "workflows/#{ERB::Util.url_encode(id)}/unpublish", {})
    end

    private

    # GET takes its payload as the query, PUT, PATCH and POST as the body.
    def request(method, path, payload)
      response = @connection.public_send(method, path, payload) { |request| request.headers['X-N8N-API-KEY'] = @api_key }
      return response.body if response.success?

      message = "n8n answered #{method.upcase} /api/v1/#{path} with #{response.status}: #{response.body.try(:dig, 'message')}"
      raise Unauthorized, message if response.status == 401
      raise NotFound, message if [403, 404].include?(response.status)

      raise DataCycleCore::N8nService::Error, message
    rescue Faraday::Error => e
      raise DataCycleCore::N8nService::Error, "n8n is unreachable: #{e.message}"
    end
  end
end
