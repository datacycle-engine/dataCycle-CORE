# frozen_string_literal: true

module DataCycleCore
  module Feature
    module ControllerFunctions
      module AutoTranslation
        extend ActiveSupport::Concern

        def auto_translations
          authorize! :create, :auto_translate

          @content = DataCycleCore::Thing.find_by(id: params[:id])
          source_locale = param_source_locale || DataCycleCore::Feature::AutoTranslation.configuration['source_lang'] || I18n.locale
          render(plain: { error: I18n.t('validation.warnings.no_data', data: 'Normalisierung', locale: helpers.active_ui_locale) }.to_json, content_type: 'application/json') && return if @content.blank?

          DataCycleCore::AutoTranslationJob.perform_later(params[:id], source_locale)
          redirect_back_or_to(root_path, notice: I18n.t('common.auto_translation_submit', locale: helpers.active_ui_locale))
        end

        private

        def param_source_locale
          params.permit(:source_locale)['source_locale']
        end
      end
    end
  end
end
