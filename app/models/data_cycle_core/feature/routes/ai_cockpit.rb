# frozen_string_literal: true

module DataCycleCore
  module Feature
    module Routes
      # The routes of DataCycleCore::N8nSessionsController and DataCycleCore::AiCockpitController.
      # DataCycleCore::N8nMcpController takes Open WebUI's token alone, so config/routes.rb draws its
      # route outside `authenticate`.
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
            get '/ai_cockpit/chats', to: 'ai_cockpit#chats', as: :ai_cockpit_chats
            get '/ai_cockpit/workflows', to: 'ai_cockpit#workflows', as: :ai_cockpit_workflows
            patch '/ai_cockpit/workflows/:id/active', to: 'ai_cockpit#switch_workflow', as: :ai_cockpit_workflow_active
            post '/ai_cockpit/workflows/:id/run', to: 'ai_cockpit#run_workflow', as: :ai_cockpit_workflow_run
            get '/ai_cockpit/workflows/:id/executions/:execution_id', to: 'ai_cockpit#workflow_execution', as: :ai_cockpit_workflow_execution
          end
        end
      end
    end
  end
end
