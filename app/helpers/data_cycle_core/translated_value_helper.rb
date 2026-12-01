# frozen_string_literal: true

module DataCycleCore
  # A translated attribute as the API delivers it: the plain value for a single requested language,
  # one {@language, @value} entry per language for several. ApiHelper mixes it in, and
  # load_object_value_object reads the property's API definition through ApiHelper#api_definition.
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

    # +value+, formatted, for an untranslatable property. For a translatable one, the value in the one
    # requested language, or one {@language, @value} entry per requested language the content has when
    # several are requested or +expand_language+ is set; a translatable embedded property gives
    # load_embedded_object's items for one language.
    #
    # @return [Object, Array<Hash>, nil] nil when the property is translatable and the content has none of
    #   +languages+
    def load_value_object(content, key, value, languages, definition = nil, expand_language = false) # rubocop:disable Style/OptionalBooleanParameter
      data_value = nil
      languages = Array.wrap(languages)

      return api_value_format(value, definition) unless content.translatable_property_names.include?(key)
      return unless content.available_locales.map(&:to_s).intersect?(languages)

      if languages.one? && !expand_language
        return load_embedded_object(content, key, languages, definition) if content.embedded_property_names.include?(key)

        data_value = I18n.with_locale(languages.first) { api_value_format(content.send(:"#{key}_overlay"), definition) } || []
      else
        data_value = []

        content.available_locales.map(&:to_s).intersection(Array.wrap(languages)).each do |locale|
          I18n.with_locale(locale) do
            o_value = content.send(:"#{key}_overlay")
            data_value << { '@language' => I18n.locale, '@value' => api_value_format(o_value, definition) } if o_value.present?
          end
        end
      end

      data_value
    end

    # The same for +o_key+ inside the object property +key+: +value+, formatted, when the content has the
    # one requested language, otherwise one {@language, @value} entry per requested language it has.
    #
    # @return [Object, Array<Hash>]
    def load_object_value_object(content, key, o_key, value, languages, definition, expand_language = false) # rubocop:disable Style/OptionalBooleanParameter
      data_value = nil
      api_property_definition = api_definition(definition)

      return api_value_format(value, api_property_definition) unless content.translatable_property_names.include?(key)

      single_value = languages.size == 1 && content.available_locales.map(&:to_s).include?(languages.first) && !expand_language

      if single_value
        data_value = api_value_format(value, api_property_definition)
      else
        data_value = []

        content.available_locales.map(&:to_s).intersection(Array.wrap(languages)).each do |locale|
          I18n.with_locale(locale) do
            o_value = content.send(:"#{key}_overlay")&.try(o_key)
            data_value << { '@language' => I18n.locale, '@value' => api_value_format(o_value, api_property_definition) } if o_value.present?
          end
        end
      end

      data_value
    end

    # The items of a translatable embedded property in every locale of the content, also when one
    # language is requested; each item's dc:translation names its locales. Each locale lists its own
    # items (a content_block item pushed without an id exists only in the push's locale), and the
    # lists are merged so that every locale's items keep the order the editor shows for that locale.
    #
    # @return [ActiveRecord::Relation, nil] the items, loaded, in that merged order
    def load_embedded_object(content, key, languages, _definition)
      return if languages.blank?
      return content.try("#{key}_overlay") unless content.translatable_property_names.include?(key)

      lists = content.available_locales.map { |locale| I18n.with_locale(locale) { content.try("#{key}_overlay").to_a } }
      records = merge_keeping_order(lists)

      DataCycleCore::Thing.by_ordered_values(records.pluck(:id)).tap { |rel| rel.send(:load_records, records) }
    end

    # One list of every locale's items in which each locale's items keep their order: an item is taken
    # once every locale that lists it has had the items before it taken, and of several such items the
    # earliest locale's goes first. With de [intro, image de, text] and en [intro, image en, text] that
    # gives [intro, image de, image en, text]. Merging one locale at a time into the list so far would
    # keep image de first even where a third locale lists [intro, image en, image de, text].
    #
    # @param lists [Array<Array<DataCycleCore::Thing>>] each locale's items in its order, the first
    #   locale's first; lists that disagree on two items' order still merge, the earlier locale winning
    # @return [Array<DataCycleCore::Thing>] every item once
    def merge_keeping_order(lists)
      pending = lists.map(&:dup)
      merged = []

      until (heads = pending.filter_map(&:first)).empty?
        item = heads.find { |head| pending.none? { |list| list.index { |other| other.id == head.id }&.positive? } } || heads.first
        merged << item
        pending.each { |list| list.reject! { |other| other.id == item.id } }
      end

      merged
    end

    # @return [Object, String] +value+ between the definition's format prepend and append ("<x>" for "<"
    #   and ">"), or +value+ itself without a format or when it is blank
    def api_value_format(value, definition)
      return value if definition.blank? || definition['format'].blank?
      return value if DataCycleCore::DataHashService.blank?(value)

      "#{definition.dig('format', 'prepend')}#{value}#{definition.dig('format', 'append')}"
    end
  end
end
