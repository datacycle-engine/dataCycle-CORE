# frozen_string_literal: true

module DataCycleCore
  module Mcp
    module Tools
      # Loads a single content by id from the mount's result space (context[:base_query]): inside an
      # endpoint its contents, instance-wide what the user sees in the backend.
      class GetContent < Base
        self.tool_name = 'get_content'
        input_schema do |locale|
          {
            type: 'object',
            properties: { id: openapi_property('getEndpointContent', 'content_id', locale:) },
            required: ['id']
          }
        end

        # Loads the content by id and renders it as the APIv4 does (Mcp::ContentPayload), plus its
        # backend_url, which the APIv4 node does not carry.
        def call(arguments:, context:)
          content = context[:base_query].query.find(arguments[:id])
          payload = DataCycleCore::Mcp::ContentPayload.new(content, collection: context[:collection])

          add_warning(payload.warning)

          payload.to_h.merge('backend_url' => DataCycleCore::Mcp.backend_url(content))
        end
      end
    end
  end
end
