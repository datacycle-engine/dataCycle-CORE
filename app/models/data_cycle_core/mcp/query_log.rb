# frozen_string_literal: true

module DataCycleCore
  module Mcp
    # Logs every MCP tool call as a user activity, the way the REST APIs log their requests.
    #
    # Why `Activity` and not a table of its own: `User#log_request_activity` is the existing,
    # best-effort way to log user requests together with their request context
    # (controller/action/referer/origin) -- the REST APIs use it through `after_action :log_activity`.
    # MCP needs only its own `activity_type` and the tool arguments in `data` from it; a second table
    # with the same columns would be the same thing twice (cleanup, permissions and reporting
    # included).
    #
    # Where the log stops: it is written from the tool block (Tools::Publication#to_mcp_tool). A call
    # the mcp gem already rejects at the input_schema (unknown argument, missing required) never
    # reaches that block and is therefore NOT logged -- MCP::Server validates the schema before
    # tool.call. Anyone who wants those too has to start at the transport (controller), not here.
    module QueryLog
      ACTIVITY_TYPE = 'mcp'

      class << self
        # Writes a log entry for a tool call.
        #
        # @param context [Hash] server context of the tool (:current_user, :stored_filter, :request)
        # @param tool [Class] the Tools::Base subclass whose #call ran
        # @param arguments [Hash] the arguments of the call, unchanged
        # @param result [Hash, Array, String, nil] return value of the tool (for the hit count)
        # @param error [StandardError, nil] on a failed call
        def record(context:, tool:, arguments:, result: nil, error: nil)
          user = context[:current_user]
          return if user.nil?

          user.log_request_activity(
            type: ACTIVITY_TYPE,
            data: {
              tool: tool.tool_name,
              arguments: arguments.presence,
              count: count_of(result),
              error: error&.message
            }.compact,
            request: context[:request],
            # As in the REST logging (`activitiable: @collection`): on the endpoint mount the
            # entry hangs off the endpoint, instance-wide off none.
            activitiable: context[:stored_filter]
          )
        rescue StandardError => e
          # Instrumentation must never turn a successful tool call into an error response: the
          # call in Tools::Publication#to_mcp_tool sits inside the rescue that builds the error response --
          # without this rescue, a write failure in the log would replace the tool's (correct)
          # result.
          Rails.logger.error("[Mcp::QueryLog] #{e.class}: #{e.message}")
          nil
        end

        private

        # The hit count of the query, when the tool reports one (search_contents, resolve_concepts,
        # ...). Without it the entry is logged without a number -- a get_content call has none.
        def count_of(result)
          result[:count] if result.is_a?(Hash)
        end
      end
    end
  end
end
