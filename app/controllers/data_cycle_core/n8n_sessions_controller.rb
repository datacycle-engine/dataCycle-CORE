# frozen_string_literal: true

module DataCycleCore
  # Where dataCycle signs its users in to n8n (DataCycleCore::Feature::AiCockpit).
  class N8nSessionsController < ApplicationController
    # nginx's auth_request asks this before it passes a request on to n8n, with that request's
    # cookies: 204 lets it pass, 401 sends a page load to #new first, 403 fails it.
    def show
      return head(:forbidden) if cannot?(:show, :n8n_workflows)
      return head(:unauthorized) unless signed_in_to_n8n?

      head :no_content
    end

    # Signs the current user in to n8n and hands the browser the session cookie n8n issued.
    def new
      authorize! :show, :n8n_workflows

      n8n_session = sign_in_to_n8n
      cookies[DataCycleCore::N8nService::COOKIE] = { value: n8n_session.token, expires: n8n_session.expires_at, httponly: true, secure: request.ssl?, same_site: :lax }

      redirect_to n8n_return_path
    rescue DataCycleCore::N8nService::Error => e
      Rails.logger.error("n8n sign in of user #{current_user.id} failed: #{e.message}")
      redirect_to authorized_root_path, alert: I18n.t('controllers.error.n8n_sign_in_failed', locale: helpers.active_ui_locale)
    end

    private

    # Signs in with the owner's credentials whoever works in n8n as its owner
    # (Feature::AiCockpit.works_as_n8n_owner?), everyone else with their own n8n account. dataCycle
    # learns the owner's n8n id only from that sign in, so the dataCycle session keeps it for
    # #signed_in_to_n8n?.
    #
    # @return [DataCycleCore::N8nService::Session]
    def sign_in_to_n8n
      return DataCycleCore::N8nAccount.sign_in(current_user) unless works_as_n8n_owner?

      n8n_session = DataCycleCore::N8nService.new.sign_in(*DataCycleCore::Feature::AiCockpit.n8n_owner_credentials)
      session[:n8n_owner_id] = n8n_session.n8n_user_id
      n8n_session
    end

    # Whether the browser's n8n session is the one dataCycle signs the current user in with. nginx asks
    # on every request, so the owner's session stops passing as soon as the user no longer works in n8n
    # as its owner.
    def signed_in_to_n8n?
      token = cookies[DataCycleCore::N8nService::COOKIE]
      return DataCycleCore::N8nService::Session.new(token).of?(session[:n8n_owner_id]) if works_as_n8n_owner?

      DataCycleCore::N8nAccount.session_of?(current_user, token)
    end

    def works_as_n8n_owner?
      DataCycleCore::Feature::AiCockpit.works_as_n8n_owner?(current_ability)
    end

    # Only a path below n8n's own, so that the parameter cannot send the browser anywhere else - and
    # not n8n's sign in page, which has nothing left to do.
    def n8n_return_path
      base = DataCycleCore::Feature::AiCockpit.n8n_path
      path = params[:return_to].to_s
      return base unless path.start_with?(base) && path.match?(%r{\A[\w\-./]+\z}) && path.exclude?('..')
      return base if path.start_with?("#{base}signin")

      path
    end
  end
end
