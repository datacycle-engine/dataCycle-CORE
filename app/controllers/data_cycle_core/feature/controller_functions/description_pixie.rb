# frozen_string_literal: true

module DataCycleCore
  module Feature
    module ControllerFunctions
      # Text suggestion of the descriptionPixie (DataCycleCore::Feature::DescriptionPixie), mixed
      # into the contents controller while that feature is enabled.
      module DescriptionPixie
        extend ActiveSupport::Concern
        include DataCycleCore::AiLectorPixieConcern

        # POST a suggestion for one attribute of a content or of one of its description blocks.
        # Answers +{ text: "..." }+ in the locale the request names, +{ text: nil }+ when the model
        # answered nothing, a failing model as AiLectorPixieConcern#render_model_failure does. A
        # block is updated through the content it is part of, which is the one the user must be
        # allowed to update.
        def generate_description
          feature = DataCycleCore::Feature::DescriptionPixie
          content = DataCycleCore::Thing.find(params[:id])
          owner = content.embedding_owner
          raise CanCan::AccessDenied if owner.nil?

          authorize! :update, owner
          key = params[:attribute_key].to_s
          raise CanCan::AccessDenied unless feature.offered?(content, key, current_user)

          render json: { text: feature.suggestion(content, key, create_locale(params.permit(:locale)), current_user) }
        rescue *DataCycleCore::AiLectorPixieConcern::MODEL_ERRORS => e
          render_model_failure(feature, e, content, key)
        end
      end
    end
  end
end
