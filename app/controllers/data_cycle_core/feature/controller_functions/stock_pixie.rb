# frozen_string_literal: true

module DataCycleCore
  module Feature
    module ControllerFunctions
      # Preview and accept of the stockPixie (DataCycleCore::Feature::StockPixie), mixed into the
      # contents controller while that feature is enabled. Both ask the content's update right and
      # whether the feature offers the attribute's wand to this user, which includes the right to
      # create its image template.
      module StockPixie
        extend ActiveSupport::Concern
        include DataCycleCore::AiLectorPixieConcern

        # POST a new image for one linked image attribute of a content. Answers
        # +{ image: <data URL>, signature: }+, +{ image: nil }+ when the content says too little to
        # draw from, a failing model as AiLectorPixieConcern#render_model_failure does.
        def generate_stock_image
          content, key = stock_pixie_attribute
          preview = DataCycleCore::Feature::StockPixie.preview(content, key, current_user, locale: create_locale(params.permit(:locale)), note: params[:note])

          render json: preview || { image: nil }
        rescue *DataCycleCore::AiLectorPixieConcern::MODEL_ERRORS => e
          render_model_failure(DataCycleCore::Feature::StockPixie, e, content, key)
        end

        # POST the image a preview answered as +stock_image+ (kept out of the log by
        # config/initializers/filter_parameter_logging.rb), which becomes an image content of its
        # own. Answers +{ id: }+ of that content, which the editor links like an uploaded one; an
        # expired preview or one not drawn for this content, attribute and user is refused, as is an
        # image that fails a validation, with that validation's message.
        def accept_stock_image
          content, key = stock_pixie_attribute
          image = DataCycleCore::Feature::StockPixie.accept(content, key, current_user, image: params[:stock_image].to_s, signature: params[:signature].to_s, locale: create_locale(params.permit(:locale)))
          return render(json: { error: pixie_message(DataCycleCore::Feature::StockPixie, :expired) }, status: :unprocessable_content) if image.nil?

          render json: { id: image.id }
        rescue ActiveRecord::RecordInvalid => e
          render json: { error: invalid_image_message(e.record).presence || pixie_message(DataCycleCore::Feature::StockPixie, :failed) }, status: :unprocessable_content
        end

        private

        # Why the image was refused, as the upload says it: the project's upload validations
        # (DataCycleCore.uploader_validations) only through Asset#full_errors -- errors.full_messages
        # answers "Translation missing" for them --, without the markup the dialog would show as text;
        # the image content's per locale (Content#errors), in the one #accept read the content in.
        #
        # @param record [DataCycleCore::Asset, DataCycleCore::Thing]
        # @return [String, nil]
        def invalid_image_message(record)
          return DataCycleCore::Utility::Sanitize::String.plain_text(record.full_errors(helpers.active_ui_locale)) if record.is_a?(DataCycleCore::Asset)

          record.i18n_errors.values.flat_map(&:full_messages).uniq.to_sentence
        end

        # @return [Array(DataCycleCore::Thing, String)] the content and the key of the attribute the
        #   request names, once the user may use its wand
        def stock_pixie_attribute
          content = DataCycleCore::Thing.find(params[:id])
          authorize! :update, content
          key = params[:attribute_key].to_s
          raise CanCan::AccessDenied unless DataCycleCore::Feature::StockPixie.offered?(content, key, current_user)

          [content, key]
        end
      end
    end
  end
end
