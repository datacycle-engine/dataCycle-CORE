# frozen_string_literal: true

module DataCycleCore
  module Api
    module V4
      # Endpoint-scoped MCP endpoint (a saved search or a watch list as the scope) -- POST
      # /api/v4/endpoints/:id/mcp, streamable HTTP transport from the mcp gem. Counterpart to
      # Api::Mcp::McpController (global there).
      #
      # It inherits from Api::V4::ApiBaseController for the token authentication, the error handling
      # and the activity log of the REST routes beside it, but it follows the backend, not the API:
      # it serves every saved search and watch list the user may open there, which `show` decides
      # where the REST routes ask for `api` (core grants `show` on every one of them to every role,
      # show_common in roles/common.yml), and its result space comes from Mcp::BackendScope, as the
      # global mount's does.
      class McpController < ApiBaseController
        before_action :prepare_url_parameters

        include DataCycleCore::McpTransportConcern

        # Handles a single streamable HTTP request against the SingleEndpointServer.
        def create
          @collection = DataCycleCore::Collection.by_id_or_slug(permitted_params[:id]).first!
          authorize! :show, @collection

          # Without this line prepare_url_parameters scopes the result space to [I18n.default_locale]
          # -> contents without a de translation are missing from the count (e.g. people without a
          # de title). Why 'all' and why the same value for both mounts: see
          # DataCycleCore::Mcp::QUERY_LANGUAGE. An explicitly requested language stays decisive.
          @language = DataCycleCore::Mcp::QUERY_LANGUAGE if permitted_params[:language].blank?

          base_query = DataCycleCore::Mcp::BackendScope.new(current_user:, collection: @collection, language: @language).base_query

          handle_mcp_request(server(base_query), allowed_origins: DataCycleCore::Feature::Mcp.allowed_origins(DataCycleCore::Mcp::Servers::SingleEndpointServer::MOUNT))
        end

        private

        def permitted_parameter_keys
          super + [:id, :language]
        end

        def server(base_query)
          DataCycleCore::Mcp::Servers::SingleEndpointServer.new(
            collection: @collection,
            base_query:,
            language: @language,
            # request: only for the query log (Mcp::QueryLog -> User#log_request_activity).
            context: { current_user:, ability: current_ability, base_url: request.base_url, request: }
          ).call
        end
      end
    end
  end
end
