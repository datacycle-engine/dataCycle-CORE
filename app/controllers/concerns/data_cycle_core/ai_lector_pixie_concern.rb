# frozen_string_literal: true

module DataCycleCore
  # Shared by the actions of the pixies on the ai_lector backend (Feature::Concerns::AiLectorPixie):
  # how a model that failed is answered.
  module AiLectorPixieConcern
    extend ActiveSupport::Concern

    # What a model that cannot be reached, refuses or answers nothing usable raises. Named in full by
    # an including module: ActiveSupport::Concern defers the include to the controller, so the
    # constant is not among that module's ancestors.
    MODEL_ERRORS = [DataCycleCore::Generic::Common::Error::EndpointError, Faraday::Error].freeze

    private

    # The error is not passed on: the ai_lector endpoint puts the whole prompt into its message. The
    # log names its status instead (missing_key, 401, 429, unfinished), which tells a missing secret
    # from a rate limit, and the editor reads the pixie's frontend.<feature_key>.failed.
    #
    # @param feature [Class] the pixie
    # @param error [StandardError] one of MODEL_ERRORS
    # @param content [DataCycleCore::Thing, nil]
    # @param key [String, nil] the attribute asked for
    def render_model_failure(feature, error, content, key)
      Rails.logger.error("[#{feature.feature_key}] #{content&.id} #{key}: #{error.class} #{error.try(:status) || error.try(:response_status)}")

      render json: { error: pixie_message(feature, :failed) }, status: :unprocessable_content
    end

    # @return [String] the pixie's frontend.<feature_key>.<name> in the editor's language
    def pixie_message(feature, name)
      I18n.t("frontend.#{feature.feature_key}.#{name}", locale: helpers.active_ui_locale)
    end
  end
end
