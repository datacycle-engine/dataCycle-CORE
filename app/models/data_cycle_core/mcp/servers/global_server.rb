# frozen_string_literal: true

module DataCycleCore
  module Mcp
    module Servers
      # Registry and factory for the global MCP server: all base_query tools (SCOPED_TOOLS, scoped
      # instance-wide here through Mcp::BackendScope) plus the tools that deliberately reach beyond
      # any single result space -- endpoint discovery and schema.
      class GlobalServer < Base
        # This mount's key under the mcp feature's :mounts -- Base#write_enabled? reads
        # :write_enabled beneath it and decides whether WRITE_TOOLS ship along, and
        # Api::Mcp::McpController its :allowed_origins.
        MOUNT = :global

        TOOLS = (SCOPED_TOOLS + SHARED_TOOLS + [
          DataCycleCore::Mcp::Tools::ListEndpoints,
          DataCycleCore::Mcp::Tools::GetSchema
        ]).freeze

        def initialize(context: {}, locale: I18n.default_locale)
          @context = context.merge(locale:)
          @locale = locale
        end

        private

        def server_name
          'datacycle-mcp'
        end
      end
    end
  end
end
