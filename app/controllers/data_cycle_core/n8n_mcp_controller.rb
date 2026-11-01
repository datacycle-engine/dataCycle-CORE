# frozen_string_literal: true

module DataCycleCore
  # Open WebUI's tool server for the workflows users build in n8n (DataCycleCore::Feature::AiCockpit).
  # n8n's own MCP server takes nothing but an n8n user's MCP key, while Open WebUI signs each request
  # with the dataCycle login of whoever chats (OauthAccessTokenStrategy) - so the request goes on to
  # n8n as that user's n8n account (DataCycleCore::N8nAccount#call_mcp), and n8n's answer comes back
  # as it is.
  #
  # Open WebUI connects to this server in every chat, and a failed connection shows an error there.
  # Whoever has no n8n account of their own therefore gets a server without tools: users without the
  # n8n permission, users who never opened n8n, and those who work in n8n as its owner
  # (Feature::AiCockpit.works_as_n8n_owner?).
  class N8nMcpController < ActionController::API
    include CanCan::ControllerAdditions
    include DataCycleCore::McpTransportConcern

    # the streamable HTTP transport's own headers, passed on in both directions. n8n refuses an MCP
    # 2026-07-28 request without Mcp-Method, and a tools/call without Mcp-Name, with 400.
    MCP_REQUEST_HEADERS = ['Accept', 'Content-Type', 'MCP-Protocol-Version', 'Mcp-Method', 'Mcp-Name', 'Mcp-Session-Id', 'Last-Event-ID'].freeze
    MCP_RESPONSE_HEADERS = ['Mcp-Session-Id', 'Allow'].freeze

    # The tools a chat finds, runs, builds and changes workflows with, those Open WebUI offers it on
    # the tool servers Meine Workflows and Workflows erstellen (datacycle-docker's openwebui/bootstrap.sh).
    # n8n's MCP server serves a key every tool it has - publish_workflow among them, which would put a
    # workflow live, and test_workflow, which would run its draft.
    CHAT_TOOLS = [
      'search_workflows', 'get_workflow_details', 'execute_workflow', 'get_workflow_execution',
      'create_workflow_from_code', 'update_workflow', 'search_nodes', 'get_node_types', 'get_workflow_sdk_reference',
      'get_workflow_best_practices', 'explore_node_resources', 'validate_workflow', 'validate_node_config'
    ].freeze

    # what the chat's model reads instead of a run of a workflow's draft (#draft_run) and instead of a
    # change of a workflow's settings (#settings_change)
    DRAFT_RUN_REFUSAL = 'dataCycle runs only the published version of a workflow from a chat: call execute_workflow ' \
                        'with executionMode "production", through a webhook, form or schedule trigger - n8n would run ' \
                        'the sub-workflows a chat trigger calls in their drafts. A workflow created or changed in a ' \
                        "chat runs once its user has published it in n8n's editor."
    SETTINGS_CHANGE_REFUSAL = 'dataCycle lets no chat change the settings of a workflow (setWorkflowSettings), as n8n ' \
                              "applies them at once, to the published version as well. The workflow's user changes " \
                              "them in n8n's editor."

    # Browsers send an Origin, MCP clients like Open WebUI's backend none - and this server has no page
    # a browser could have come from.
    before_action { head :forbidden if request.origin.present? }

    # Passes the request on to n8n as the user's n8n account, or answers it as a server without tools.
    # HEAD gets the MCP transport's 405 here: n8n answers it with 401 whatever the key, which
    # N8nAccount#call_mcp would take for a refused key and renew.
    def create
      return head(:method_not_allowed) if request.head?

      account = own_n8n_account
      return handle_mcp_request(MCP::Server.new(name: 'n8n'), allowed_origins: []) if account.nil?
      return head(:forbidden) if calls_other_tools?
      return refuse(draft_run, DRAFT_RUN_REFUSAL) if draft_run
      return refuse(settings_change, SETTINGS_CHANGE_REFUSAL) if settings_change

      n8n_response = account.call_mcp(request.method_symbol, request.raw_post.presence, MCP_REQUEST_HEADERS.index_with { |name| request.headers[name] }.compact_blank)
      MCP_RESPONSE_HEADERS.each { |name| response.set_header(name, n8n_response.headers[name]) if n8n_response.headers[name] }
      render body: n8n_response.body, status: n8n_response.status, content_type: n8n_response.headers['Content-Type']
    rescue DataCycleCore::N8nService::Error => e
      Rails.logger.error("n8n MCP request of user #{current_user.id} failed: #{e.message}")
      head :bad_gateway
    end

    private

    def current_ability
      @current_ability ||= DataCycleCore::Ability.new(current_user, session)
    end

    def own_n8n_account
      return if cannot?(:show, :n8n_workflows) || DataCycleCore::Feature::AiCockpit.works_as_n8n_owner?(current_ability)

      DataCycleCore::N8nAccount.find_by(user: current_user)
    end

    # The request's tools/call messages, each with its params as an object.
    def tool_calls
      @tool_calls ||= Array.wrap(JSON.parse(request.raw_post.presence || '[]')).filter_map do |message|
        next unless message.is_a?(Hash) && message['method'] == 'tools/call'

        message.merge('params' => message['params'].is_a?(Hash) ? message['params'] : {})
      end
    end

    # Whether the request calls a tool beyond CHAT_TOOLS. A body that does not parse counts as well, as
    # n8n's own parser might read it differently.
    def calls_other_tools?
      tool_calls.any? { |message| CHAT_TOOLS.exclude?(message.dig('params', 'name')) }
    rescue JSON::ParserError
      true
    end

    # The request's call of execute_workflow that runs a draft: in any mode but production, the one mode
    # that runs the published version, or through a chat trigger (inputs.chatInput). n8n runs the latter
    # in its execution mode chat, in which an Execute Sub-workflow node runs the draft of the workflow it
    # calls. n8n fills in the user's credentials wherever a chat creates a workflow or adds a node, and
    # create_workflow_from_code makes the workflow available to MCP, so a chat could otherwise build or
    # change something and run it in one go.
    def draft_run
      tool_calls.find do |message|
        next false unless message.dig('params', 'name') == 'execute_workflow'

        run = arguments(message)
        run['executionMode'] != 'production' || (run['inputs'].is_a?(Hash) && run['inputs'].key?('chatInput'))
      end
    end

    # The request's call of update_workflow that changes the workflow's settings. Unlike its nodes and
    # connections, n8n keeps no draft of them: a published workflow runs with a changed error
    # workflow, caller policy or timeout at once, without its user publishing anything.
    def settings_change
      tool_calls.find do |message|
        message.dig('params', 'name') == 'update_workflow' &&
          Array.wrap(arguments(message)['operations']).any? { |operation| operation.is_a?(Hash) && operation['type'] == 'setWorkflowSettings' }
      end
    end

    # a tools/call message's arguments, those that are no object as none
    def arguments(message)
      arguments = message.dig('params', 'arguments')
      arguments.is_a?(Hash) ? arguments : {}
    end

    # Answers a tools/call message with a JSON-RPC error, which Open WebUI hands the chat's model as the
    # tool's result - of a bare 403 it would only learn "Server returned an error response".
    def refuse(message, reason)
      render status: :forbidden, json: { jsonrpc: '2.0', id: message['id'], error: { code: -32_602, message: reason } }
    end
  end
end
