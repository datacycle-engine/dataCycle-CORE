# frozen_string_literal: true

module DataCycleCore
  class PasswordsController < Devise::PasswordsController
    layout -> { params[:viewer_layout].presence || 'data_cycle_core/devise' }

    def edit
      @redirect_url = allowed_redirect_url

      super
    end

    def create
      resource = resource_class.find_or_initialize_with_errors(resource_class.reset_password_keys, resource_params, :not_found)

      if resource.respond_to?(:recoverable?) && !resource.recoverable?
        set_flash_message(:alert, :not_recoverable)
        redirect_to new_password_path(resource_name)
      else
        super
      end
    end

    protected

    def after_resetting_password_path_for(resource)
      allowed_redirect_url.presence || super
    end

    # only honor a caller-supplied redirect_url when it passes the UserApi
    # host allowlist; otherwise ignore it (open-redirect protection, DC-11)
    def allowed_redirect_url
      return if params[:redirect_url].blank?

      params[:redirect_url] if DataCycleCore::Feature::UserApi.redirect_url_allowed?(params[:redirect_url])
    end
  end
end
