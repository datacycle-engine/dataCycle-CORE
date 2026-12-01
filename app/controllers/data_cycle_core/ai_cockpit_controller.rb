# frozen_string_literal: true

module DataCycleCore
  # The AI cockpit's start page (DataCycleCore::Feature::AiCockpit), in a layout without the backend's
  # interface. Chats and workflows load as Turbo Frames of their own, so that a service that is down
  # takes only its own tile with it (javascripts/ai_cockpit/tile_frames.js).
  #
  # The tiles answer JSON as well, for the KI-Plattform's portal, which shows them on a site of its own
  # and signs in with an OAuth token (AiCockpitAccessTokenStrategy); their links lead to this instance.
  #
  # The page speaks the user's UI locale throughout, so its views translate without `locale:`.
  class AiCockpitController < ApplicationController
    # The longest chat URL the composer hands over to Open WebUI; beyond it the composer asks the user
    # to shorten the question.
    MAX_CHAT_URL_LENGTH = 8000

    layout 'data_cycle_core/ai_cockpit'

    # ErrorHandler answers a permission the user lacks with 401, which a client signed in with a token
    # (AiCockpitAccessTokenStrategy) takes for one to renew; 403 tells it that a new token changes
    # nothing. A page gets redirected either way. Development raises, as ErrorHandler leaves it.
    rescue_from CanCan::AccessDenied, with: :forbidden unless Rails.env.development?

    skip_forgery_protection if: -> { DataCycleCore::AiCockpitAccessTokenStrategy.authenticated?(request) }
    before_action :authorize_start_page
    # A tile's address reached outside its frame, e.g. as the page to return to after signing in
    # again, would show the bare tile, and a format other than HTML or JSON would find no template.
    before_action :redirect_to_start_page, only: [:chats, :workflows], unless: -> { turbo_frame_request? || request.format.json? }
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
    # empty 503 would leave the tile's placeholder in place for good. JSON has no tile to leave empty,
    # so it refuses whoever may not chat.
    def chats
      raise CanCan::AccessDenied if request.format.json? && !helpers.ai_cockpit_openwebui_url

      @chats = DataCycleCore::OpenWebuiChats.recent(current_user) if helpers.ai_cockpit_openwebui_url
      render layout: false
    rescue DataCycleCore::OpenWebuiService::Error => e
      Rails.logger.warn("The chats of user #{current_user.id} are unavailable: #{e.message}")
      render layout: false, status: :service_unavailable
    end

    # The user's workflows in n8n (DataCycleCore::AiCockpitWorkflows), nothing for whoever may not work
    # in n8n, and in JSON a refusal as in #chats. The answer brings the briefing under the greeting and
    # "Auf einen Blick" along, which shows the next run. While n8n does not answer, the tile shows the workflows
    # last read, and its error with a retry where it read none before, in a 503 with a body like #chats.
    def workflows
      raise CanCan::AccessDenied if request.format.json? && !helpers.ai_cockpit_workflows?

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

    # log_url, where the execution opens in n8n, only for whoever opens it there; both absolute, for
    # the portal as for the tile. A successful run that left a link (AiCockpitWorkflowsHelper#ai_cockpit_result_link)
    # adds result_url and result_label, which the toast links instead of the log.
    def render_run(run, status: :ok)
      json = {
        status: run.status,
        poll_url: ai_cockpit_workflow_execution_url(run.workflow_id, run.execution_id),
        log_url: (helpers.ai_cockpit_n8n_url("workflow/#{run.workflow_id}/executions/#{run.execution_id}") if run.own)
      }
      if (result_link = helpers.ai_cockpit_result_link(run.result_link))
        json[:result_url] = result_link[:url]
        json[:result_label] = result_link[:label]
      end

      render status:, json:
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
