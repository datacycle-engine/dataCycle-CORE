# frozen_string_literal: true

module DataCycleCore
  module Feature
    module Routes
      # The routes of DataCycleCore::N8nSessionsController and of the start page itself
      # (DataCycleCore::AiCockpitController#show). Its tiles also take an OAuth token
      # (AiCockpitAccessTokenStrategy), and DataCycleCore::N8nMcpController takes Open WebUI's token
      # alone, so config/routes.rb draws both outside `authenticate`.
      module AiCockpit
        # @param router [ActionDispatch::Routing::Mapper] the engine's routes while they are drawn
        def self.extend(router)
          router.instance_exec do
            # nginx's auth_request takes nothing but the status. json keeps the redirects page loads get
            # off it - UserRegistrationCheck's to the consent, and the failure app's to the sign in, which
            # answers a request without a login with 401 instead.
            get '/n8n_session', to: 'n8n_sessions#show', as: :n8n_session, defaults: { format: :json }
            get '/n8n_session/new', to: 'n8n_sessions#new', as: :new_n8n_session

            get '/ai_cockpit', to: 'ai_cockpit#show', as: :ai_cockpit
          end
        end
      end
    end
  end
end
