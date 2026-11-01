# frozen_string_literal: true

module DataCycleCore
  class RegistrationsController < Devise::RegistrationsController
    include DataCycleCore::ErrorHandler

    invisible_captcha only: :create, on_spam: :bot_account_detected, scope: :user
    before_action :configure_permitted_parameters, if: :devise_controller?

    layout 'data_cycle_core/devise'

    def create
      build_resource(sign_up_params)
      resource.save if valid_additional_attributes?(params.dig('user', 'additional_attributes'))

      yield resource if block_given?
      if resource.persisted?
        if resource.active_for_authentication?
          set_flash_message! :notice, :signed_up
          sign_up(resource_name, resource)
          respond_with resource, location: after_sign_up_path_for(resource)
        else
          set_flash_message! :notice, :"signed_up_but_#{resource.inactive_message}"
          expire_data_after_sign_in!
          respond_with resource, location: after_inactive_sign_up_path_for(resource)
        end

        DataCycleCore::Feature::UserRegistration.notify_users(resource) if DataCycleCore::Feature::UserRegistration.new_user_notification?
      else
        clean_up_passwords resource
        set_minimum_password_length
        respond_with resource
      end
    end

    protected

    def configure_permitted_parameters
      devise_parameter_sanitizer.permit :sign_up, keys: [:given_name, :family_name, :name, { user_group_ids: [], additional_attributes: {} }]
    end

    private

    def sign_up_params
      DataCycleCore::Feature::UserRegistration.restrict_to_offered_user_groups(super)
    end

    def bot_account_detected
      redirect_to new_user_registration_path
    end

    def valid_additional_attributes?(additional_attributes)
      (DataCycleCore::Feature::UserRegistration.terms_conditions_url.blank? || additional_attributes&.key?('terms_conditions_at')) &&
        (DataCycleCore::Feature::UserRegistration.privacy_policy_url.blank? || additional_attributes&.key?('privacy_policy_at'))
    end
  end
end
