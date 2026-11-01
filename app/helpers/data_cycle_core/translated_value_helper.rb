# frozen_string_literal: true

module DataCycleCore
  # A translated attribute as the API delivers it: the plain value for a single requested language,
  # one {@language, @value} entry per language for several.
  module TranslatedValueHelper
    # With several languages and none of them maintained, the description in the current locale stands
    # in, tagged with the default locale.
    #
    # @param content [#description] a concept or concept scheme, or one of their history rows
    # @param languages [Array<String>] the requested languages
    # @return [String, Array<Hash>, nil]
    def render_description(content, languages)
      return if languages.blank?

      return_data = nil

      if languages.one?
        return_data = I18n.with_locale(languages.first) { content.description }
      else
        value_container = []

        languages.each do |language|
          I18n.with_locale(language) do
            next if content.description.blank?

            value_container << { '@language' => language, '@value' => content.description }
          end
        end

        return_data = value_container.presence || (content.description.present? ? [{ '@language' => I18n.default_locale, '@value' => content.description }] : nil)
      end

      return_data.presence
    end

    # @param item [#name]
    # @param languages [Array<String>] the requested languages
    # @return [String, Array<Hash>, nil] the name as a slug
    def render_slugified_name(item, languages)
      return if languages.blank?

      return_data = nil

      if languages.one?
        return_data = I18n.with_locale(languages.first) { item.try(:name).presence&.to_s&.to_slug }
      else
        value_container = []

        languages.each do |language|
          I18n.with_locale(language) do
            next if item.name.blank?

            value_container << { '@language' => language, '@value' => item.try(:name)&.to_s.presence&.to_slug }
          end
        end

        return_data = value_container
      end

      return_data.presence
    end
  end
end
