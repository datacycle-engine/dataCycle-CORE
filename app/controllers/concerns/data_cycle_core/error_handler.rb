# frozen_string_literal: true

module DataCycleCore
  module ErrorHandler
    extend ActiveSupport::Concern

    DATABASE_UNAVAILABLE_RETRY_AFTER = 30

    included do
      # Rails tries the handlers last declared first and looks at an exception's cause only when none
      # matches the exception itself: declared first, this fallback leaves every StatementInvalid
      # subclass handled below - RecordNotUnique, QueryCanceled - to its own handler.
      rescue_from ActiveRecord::StatementInvalid, with: :statement_invalid if self <= ActionController::API

      unless Rails.env.development?
        rescue_from CanCan::AccessDenied, with: :unauthorized
        rescue_from ActiveRecord::RecordNotFound, with: :not_found
        rescue_from ActionController::UnknownFormat, with: :not_acceptable
        rescue_from ActionController::InvalidAuthenticityToken, with: :unprocessable_entity
        rescue_from ActionController::BadRequest, with: :bad_request
        rescue_from ActiveRecord::RecordNotUnique, with: :conflict
        rescue_from DataCycleCore::Error::Filter::DateFilterRangeError, with: :stored_filter_error
        rescue_from DataCycleCore::Error::Filter::FilterRecursionError, with: :stored_filter_error
        rescue_from DataCycleCore::Error::Filter::UnknownFilterMethodError, with: :stored_filter_error
        rescue_from PG::StatementTooComplex, with: :bad_request
      end

      rescue_from DataCycleCore::Error::Api::TimeOutError, with: :too_many_requests
      rescue_from ActiveRecord::QueryCanceled, PG::QueryCanceled, with: :too_many_requests
      rescue_from DataCycleCore::Error::Api::InvalidArgumentError, with: :bad_request
      rescue_from DataCycleCore::Error::Api::BadRequestError, with: :bad_request_api_error
      rescue_from DataCycleCore::Error::BadRequestError, with: :bad_request_error
      rescue_from DataCycleCore::Error::Api::ExpiredContentError, with: :expired_content_api_error
      rescue_from DataCycleCore::Error::ExternalSystemDeactivatedError, with: :conflict

      rescue_from DataCycleCore::Error::Download::InvalidSerializationFormatError, with: :user_interface_error
      rescue_from DataCycleCore::Error::Download::SerializationError, with: :user_interface_error
    end

    private

    def forbidden(exception)
      redirect_to_root_with_error exception, :forbidden
    end

    def unauthorized(exception)
      redirect_to_root_with_error exception, :unauthorized
    end

    def unprocessable_entity(exception)
      redirect_to_root_with_error exception, :unprocessable_entity
    end

    def bad_request_api_error(exception)
      return if performed?

      api_errors = Array.wrap(exception.data).map do |error|
        {
          source: {
            parameter: error[:parameter_path]
          },
          title: I18n.t("exceptions.#{exception.class.name.underscore}.#{error[:type]}", default: exception.message, locale: :en),
          detail: error[:detail]
        }
      end
      render json: { errors: api_errors }, layout: false, status: :bad_request
    end

    def bad_request_error(e)
      return if performed?

      respond_to do |format|
        format.json do
          render json: { errors: e.formatted_errors }, layout: false, status: :bad_request
        end
        format.any { head :bad_request }
      end
    end

    def expired_content_api_error(exception)
      return if performed?

      api_errors = exception.data.map do |error|
        {
          source: {
            pointer: error[:pointer_path]
          },
          title: I18n.t("exceptions.#{exception.class.name.underscore}.#{error[:type]}", default: exception.message, locale: :en),
          detail: error[:detail]
        }
      end
      render json: { errors: api_errors }, layout: false, status: :not_found
    end

    def content_api_error(exception)
      [
        {
          source: {
            pointer: request.env['action_dispatch.original_path'] || request.path
          },
          detail: I18n.t("exceptions.#{exception.class.name.underscore}", default: exception_message(exception), locale: :en)
        }
      ]
    end

    def user_interface_error(exception)
      return if performed?

      # Stateless API/token clients (e.g. the widgets middleware) must get the HTTP status
      # code, never an HTML redirect they can't consume. Interactive browser sessions keep
      # the redirect + flash.
      redirect_back_or_to(root_path, alert: I18n.t("exceptions.#{exception.class.name.underscore}", default: exception_message(exception), locale: helpers.active_ui_locale), allow_other_host: false) && return if is_a?(ApplicationController) && !api_token_request?

      bad_request(exception)
    end

    # Mirrors ApiBearerTokenStrategy / ApiTokenStrategy: authenticated via an HTTP token
    # (Authorization: Token|Bearer …) or the ?token= param.
    def api_token_request?
      ActionController::HttpAuthentication::Token.token_and_options(request).present? || params[:token].present?
    end

    def not_acceptable
      return if performed?

      head :not_acceptable
    end

    def bad_request(exception)
      return if performed?

      respond_to do |format|
        format.json do
          api_errors = [{ title: I18n.t("exceptions.#{exception.class.name.underscore}", locale: :en) }] if I18n.exists?("exceptions.#{exception.class.name.underscore}", locale: :en)

          if api_errors.present?
            render json: { errors: api_errors }, layout: false, status: :bad_request
          else
            head :bad_request
          end
        end
        format.any { head :bad_request }
      end
    end

    def too_many_requests
      return if performed?

      head :too_many_requests, { 'Retry-After': 60 }
    end

    # Two failures reach an API controller as StatementInvalid where :bad_request would blame the
    # caller: a database that cannot run any statement (out of disk or memory, restarting), and a
    # column a deploy dropped or renamed under this process. The outage is checked first, as stale?
    # queries the database that just failed. Rescued here, the outage reaches AppSignal only through
    # the report.
    def statement_invalid(exception)
      if DataCycleCore::Error.database_unavailable?(exception)
        Rails.error.report(exception, handled: true)
        return service_unavailable(retry_after: DATABASE_UNAVAILABLE_RETRY_AFTER)
      end

      return service_unavailable(retry_after: DataCycleCore::StaleProcess::RETRY_AFTER) if DataCycleCore::StaleProcess.stale?

      bad_request(exception)
    end

    def service_unavailable(retry_after:)
      return if performed?

      head :service_unavailable, { 'Retry-After': retry_after }
    end

    def not_found(exception)
      return if performed?

      respond_to do |format|
        format.html { render 'data_cycle_core/exceptions/not_found_exception', status: :not_found } if is_a?(ApplicationController)
        format.json { render status: :not_found, json: { errors: content_api_error(exception) } }
        format.js { render status: :not_found, js: "console.warn('#{I18n.t("exceptions.#{exception.class.name.underscore}", default: exception_message(exception), locale: helpers.active_ui_locale)}')" } if render_js_error?
        format.any { head :not_found }
      end
    end

    def conflict(exception)
      return if performed?

      respond_to do |format|
        format.html { render 'data_cycle_core/exceptions/conflict_exception', status: :conflict } if is_a?(ApplicationController)
        format.json { render status: :conflict, json: { errors: content_api_error(exception) } }
        format.js { render status: :conflict, js: "console.warn('#{I18n.t("exceptions.#{exception.class.name.underscore}", default: exception_message(exception), locale: helpers.active_ui_locale)}')" } if render_js_error?
        format.any { head :conflict }
      end
    end

    def redirect_to_root_with_error(exception, status_code, root_path_params = {})
      return if performed?

      respond_to do |format|
        format.html { redirect_to authorized_root_path(nil, root_path_params), alert: I18n.t("exceptions.#{exception.class.name.underscore}", default: exception_message(exception), locale: helpers.active_ui_locale), allow_other_host: false } if is_a?(ApplicationController)
        format.json { render status: status_code, json: { errors: content_api_error(exception) } }
        format.js { render status: status_code, js: "console.error('#{I18n.t("exceptions.#{exception.class.name.underscore}", default: exception_message(exception), locale: helpers.active_ui_locale)}')" } if render_js_error?
        format.any { head status_code }
      end
    end

    # The redirect resets the request's filters, so a filter failing on the redirect's own target comes
    # from elsewhere - a forced user filter (user_filters.yml) naming no filter method, say - and a
    # second redirect would only loop.
    def stored_filter_error(exception)
      return bad_request(exception) if is_a?(ApplicationController) && request.fullpath == authorized_root_path(nil, { reset: true })

      redirect_to_root_with_error(exception, :bad_request, { reset: true })
    end

    # rails-ujs sets X-Requested-With on every remote request, so a non-XHR .js GET is a foreign <script> tag, not our UI
    def render_js_error?
      is_a?(ApplicationController) && request.xhr?
    end

    def exception_message(exception)
      exception&.message&.encode('UTF-8', 'binary', invalid: :replace, undef: :replace, replace: '')
    end
  end
end
