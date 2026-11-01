# frozen_string_literal: true

module DataCycleCore
  module Feature
    # Open WebUI and n8n, which datacycle-docker starts together under the compose profile of the same
    # name. Everything dataCycle does for them follows this feature, so an instance without them has
    # none of it: the start page with its menu link and the permissions behind them, Open WebUI's
    # OAuth client and the `mcp` scope its login token reaches the MCP mounts with
    # (DataCycleCore::OauthAccessTokenStrategy), the sign in to n8n, and the tool server that takes
    # Open WebUI's chats to the user's own workflows in n8n (DataCycleCore::N8nMcpController).
    #
    # n8n runs below `:n8n: :path:` on dataCycle's own host. Its single sign-on is a licensed feature,
    # so dataCycle logs in on the user's behalf (DataCycleCore::N8nAccount) and hands the browser the
    # session cookie n8n issues; nginx asks DataCycleCore::N8nSessionsController#show before it passes
    # a request on to n8n.
    class AiCockpit < Base
      class << self
        # @return [Module] the routes of the start page and of the sign in to n8n, drawn only while the
        #   feature is enabled
        def routes_module
          DataCycleCore::Feature::Routes::AiCockpit
        end

        # @return [String] where the browser reaches n8n, e.g. /n8n/
        def n8n_path
          configuration.dig(:n8n, :path)
        end

        # @return [String] where dataCycle reaches n8n, e.g. http://n8n:5678
        def n8n_internal_url
          configuration.dig(:n8n, :internal_url)
        end

        # @return [String] the tag of the workflows the start page shows, e.g. aicockpit
        def n8n_tag
          configuration.dig(:n8n, :tag)
        end

        # @return [String, nil] where the browser reaches Open WebUI, e.g. https://ai.example.com
        def openwebui_url
          configuration.dig(:openwebui, :url).presence
        end

        # @return [String] where dataCycle reaches Open WebUI, e.g. http://openwebui:8080
        def openwebui_internal_url
          configuration.dig(:openwebui, :internal_url)
        end

        # The start page (DataCycleCore::AiCockpitController) brings both services together, so either
        # permission opens it, and each part of it shows only to whoever holds the permission it needs.
        #
        # @param ability [DataCycleCore::Ability]
        def start_page_for?(ability)
          ability.can?(:show, :openwebui_chat) || ability.can?(:show, :n8n_workflows)
        end

        # @return [ActiveSupport::HashWithIndifferentAccess] models, data sources, prompts and links of
        #   the start page
        def start_page
          configuration[:start_page]
        end

        # The instance owner, as datacycle-docker provisions it in n8n: inviting a user takes an
        # owner's session, and whoever .works_as_n8n_owner? signs in with it.
        #
        # @return [Array(String, String)] email and password
        def n8n_owner_credentials
          [ENV.fetch('N8N_OWNER_EMAIL', nil), ENV.fetch('N8N_OWNER_PASSWORD', nil)]
        end

        # n8n's community edition has no admin role - inviting one or changing a role takes a license
        # (feat:advancedPermissions) - so whoever administers n8n (system_admin.yml) works in it as its
        # owner, not with an n8n account of their own. They still reach n8n only through :show.
        #
        # @param ability [DataCycleCore::Ability]
        def works_as_n8n_owner?(ability)
          ability.can?(:work_as_owner, :n8n_workflows)
        end

        # The permissions of this feature that a user group grants its members (roles/common.yml), taken
        # from the permissions list so that the user group form offers what the role files grant.
        #
        # @return [Array<String>] e.g. ["openwebui_chat", "n8n_workflows"]
        def user_group_permissions
          DataCycleCore::Abilities::PermissionsList.list
            .select { |permission| permission[:definition].try(:feature) == self }
            .filter_map { |permission| permission[:condition].try(:permission_key)&.to_s }
            .uniq
        end
      end
    end
  end
end
