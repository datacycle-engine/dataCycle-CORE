# frozen_string_literal: true

module DataCycleCore
  module AiCockpitTestHelper
    N8N_OWNER_CREDENTIALS = ['owner@example.com', 'Owner1Secret'].freeze

    # the way an instance lets a user chat and work in n8n: through a user group that grants it
    def grant_ai_cockpit(user)
      DataCycleCore::UserGroup.create!(name: "AI cockpit #{SecureRandom.hex(4)}", permissions: DataCycleCore::Feature::AiCockpit.user_group_permissions, users: [user])
    end

    # @param permissions [Array<String>] e.g. "openwebui_chat" alone
    def grant(user, *permissions)
      DataCycleCore::UserGroup.create!(name: "AI cockpit #{SecureRandom.hex(4)}", permissions:, users: [user])
    end

    # The OpenRouter key's usage stays out unless a test sets one, so no page asks openrouter.ai.
    def get_with_openwebui(path, url: 'https://ai.example.com', usage: nil, **)
      DataCycleCore::OpenRouterUsage.stub(:current, usage) do
        DataCycleCore::Feature::AiCockpit.stub(:openwebui_url, url) { get(path, **) }
      end
    end

    # Answers n8n's public API from fakes (DataCycleCore::N8nPublicApiFake) per n8n login, in place of
    # DataCycleCore::N8nPublicApiKey.use: each login's project is project-<email>, and n8n does not
    # answer a login without a fake.
    #
    # @param apis [Hash{String => DataCycleCore::N8nPublicApiFake}] per email, the owner's being
    #   N8N_OWNER_CREDENTIALS.first
    def with_n8n_logins(apis, &)
      use = lambda do |email, _password, &block|
        api = apis.fetch(email) { raise DataCycleCore::N8nService::Error, 'n8n is unreachable: connection refused' }
        block.call(api, "project-#{email}")
      end

      DataCycleCore::Feature::AiCockpit.stub(:n8n_owner_credentials, N8N_OWNER_CREDENTIALS) do
        DataCycleCore::N8nPublicApiKey.stub(:use, use, &)
      end
    end
  end
end
