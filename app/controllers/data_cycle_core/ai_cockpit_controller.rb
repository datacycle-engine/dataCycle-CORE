# frozen_string_literal: true

module DataCycleCore
  # The AI cockpit's start page (DataCycleCore::Feature::AiCockpit), in a layout without the backend's
  # interface. Chats and workflows load as Turbo Frames of their own, so that a service that is down
  # takes only its own tile with it (javascripts/ai_cockpit/tile_frames.js).
  #
  # The page speaks the user's UI locale throughout, so its views translate without `locale:`.
  class AiCockpitController < ApplicationController
    # The longest chat URL the composer hands over to Open WebUI; beyond it the composer asks the user
    # to shorten the question.
    MAX_CHAT_URL_LENGTH = 8000

    layout 'data_cycle_core/ai_cockpit'

    before_action :authorize_start_page
    # A tile's address reached outside its frame, e.g. as the page to return to after signing in
    # again, would show the bare tile.
    before_action :redirect_to_start_page, only: [:chats, :workflows], unless: :turbo_frame_request?
    around_action :translate_in_ui_locale

    # The page itself, with the composer, "Auf einen Blick" and a frame per tile.
    def show
      # The page references content-hashed Vite assets, so a cached copy would keep loading stale
      # ones after a deploy; the assets themselves stay cached by their hash.
      response.headers['Cache-Control'] = 'no-store'

      @usage = DataCycleCore::OpenRouterUsage.current
    end

    # The user's latest chats in Open WebUI, nothing for whoever may not chat. While Open WebUI does
    # not answer, the tile shows its error with a retry, as it would for a frame that fails to load.
    #
    # Turbo renders a failed frame answer as it would a successful one, but only one with a body: an
    # empty 503 would leave the tile's placeholder in place for good.
    def chats
      @chats = DataCycleCore::OpenWebuiChats.recent(current_user) if helpers.ai_cockpit_openwebui_url
      render layout: false
    rescue DataCycleCore::OpenWebuiService::Error => e
      Rails.logger.warn("The chats of user #{current_user.id} are unavailable: #{e.message}")
      render layout: false, status: :service_unavailable
    end

    # The user's workflows in n8n (DataCycleCore::AiCockpitWorkflows), nothing for whoever may not work
    # in n8n. The answer brings "Auf einen Blick" along, which shows the next run and the failed
    # workflows. While n8n does not answer, the tile shows the workflows last read, and its error with
    # a retry where it read none before, in a 503 with a body like #chats.
    def workflows
      if helpers.ai_cockpit_workflows?
        @workflows = DataCycleCore::AiCockpitWorkflows.new(current_user, current_ability).read
        @usage = DataCycleCore::OpenRouterUsage.current
      end

      render layout: false
    rescue DataCycleCore::N8nService::Error
      render layout: false, status: :service_unavailable
    end

    # Switches the triggers of a workflow on or off for javascripts/ai_cockpit/workflows.js, which
    # sends the version_id a pause answers back with "Rückgängig"; 404 refuses a workflow the user may
    # not switch.
    def switch_workflow
      raise CanCan::AccessDenied unless helpers.ai_cockpit_workflows?

      version_id = DataCycleCore::AiCockpitWorkflows.new(current_user, current_ability).switch(
        params[:id],
        active: ActiveModel::Type::Boolean.new.cast(params.require(:active)),
        version_id: params[:version_id].presence
      )

      render json: { version_id: }
    rescue DataCycleCore::AiCockpitWorkflows::NotSwitchable
      head :not_found
    rescue DataCycleCore::N8nService::Error => e
      Rails.logger.error("Switching workflow #{params[:id]} for user #{current_user.id} failed: #{e.message}")
      head :bad_gateway
    end

    # Runs a workflow for javascripts/ai_cockpit/workflow_runs.js, which follows the run at the
    # answer's poll_url: 404 refuses a workflow the user may not run, 409 one that runs already.
    def run_workflow
      raise CanCan::AccessDenied unless helpers.ai_cockpit_workflows?

      render_run DataCycleCore::AiCockpitWorkflows.new(current_user, current_ability).run(params[:id]), status: :accepted
    rescue DataCycleCore::AiCockpitWorkflows::NotRunnable
      head :not_found
    rescue DataCycleCore::AiCockpitWorkflows::AlreadyRunning
      head :conflict
    rescue DataCycleCore::N8nService::Error => e
      Rails.logger.error("Running workflow #{params[:id]} for user #{current_user.id} failed: #{e.message}")
      head :bad_gateway
    end

    # The status of an execution #run_workflow began, as javascripts/ai_cockpit/workflow_runs.js asks
    # for it until the execution ends.
    def workflow_execution
      raise CanCan::AccessDenied unless helpers.ai_cockpit_workflows?

      render_run DataCycleCore::AiCockpitWorkflows.new(current_user, current_ability).execution(params[:id], params[:execution_id])
    rescue DataCycleCore::AiCockpitWorkflows::NotRunnable
      head :not_found
    rescue DataCycleCore::N8nService::Error
      head :bad_gateway
    end

    private

    # log_url, where the execution opens in n8n, only for whoever opens it there
    def render_run(run, status: :ok)
      render status:, json: {
        status: run.status,
        poll_url: ai_cockpit_workflow_execution_path(run.workflow_id, run.execution_id),
        log_url: (helpers.ai_cockpit_n8n_path("workflow/#{run.workflow_id}/executions/#{run.execution_id}") if run.own)
      }
    end

    def authorize_start_page
      raise CanCan::AccessDenied unless DataCycleCore::Feature::AiCockpit.start_page_for?(current_ability)
    end

    def redirect_to_start_page
      redirect_to ai_cockpit_path
    end

    def translate_in_ui_locale(&)
      I18n.with_locale(helpers.active_ui_locale, &)
    end
  end
end
