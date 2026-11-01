# frozen_string_literal: true

module DataCycleCore
  module Content
    module Extensions
      module DefaultValue
        CONTENT_TYPE_CLASSIFICATION_KEYS = [
          'data_type',
          'schema_types'
        ].freeze

        def add_default_values(data_hash:, current_user: nil, new_content: false, force: false, partial: false, keys: nil)
          default_value_keys = Array.wrap(keys.presence || default_value_property_names).intersection(default_value_property_names)

          # BUG: if attribute_blank? is used on content in new language, translated_locales will include the new language after this method call
          default_value_keys = if force
                                 default_value_keys.reject { |k| data_hash.key?(k) }
                               elsif new_content
                                 default_value_keys.select { |k| attribute_blank?(data_hash, k) }
                               elsif !partial && translated_locales.presence&.exclude?(I18n.locale)
                                 default_value_keys.select { |k| attribute_blank?(data_hash, k) }.intersection(translatable_property_names)
                               else
                                 default_value_keys.select { |k| attribute_blank?(data_hash, k) }.intersection(data_hash.keys)
                               end

          return data_hash if default_value_keys.blank?

          default_value_keys.each do |property_name|
            DataCycleCore::Utility::DefaultValue::Base.default_values(property_name, data_hash, self, current_user, force)
          end

          data_hash
        end

        # Writes the defaults for a template change (#52674) into every locale: the content-type
        # classifications follow the new template, and every attribute left blank gets its default as on
        # creation. A conversion drops what the import re-maps (TemplateConversion#obsolete_property_names_for),
        # so an attribute the import does not deliver would otherwise stay blank.
        #
        # @return [Boolean] whether every locale was saved
        def set_template_default_values
          # a content without any translation still needs the content-type classifications of its new template
          (available_locales.presence || [I18n.locale]).all? do |locale|
            I18n.with_locale(locale) do
              data_hash = {}
              add_default_values(data_hash:, force: true, keys: CONTENT_TYPE_CLASSIFICATION_KEYS)
              add_default_values(data_hash:, new_content: true)
              set_data_hash(data_hash:, template_changed: true)
            end
          end
        end

        def default_value(key, user, data_hash = {})
          return unless default_value_property_names.include?(key)

          DataCycleCore::Utility::DefaultValue::Base.default_values(key, data_hash, self, user)

          value = data_hash[key]

          return if value.blank? && !value.is_a?(FalseClass)

          set_memoized_attribute(key, value)
        end

        def default_values_as_form_data(keys:, user:, data_hash: {})
          return_value = {}

          data_hash = data_hash.to_h if data_hash.is_a?(ActionController::Parameters)

          data_hash.each { |key, value| set_memoized_attribute(key, value) }

          keys&.each do |key|
            value = default_value(key.attribute_name_from_key, user, data_hash)

            next if DataCycleCore::DataHashService.blank?(value)

            attribute_key = "thing[datahash][#{key}]"
            attribute_key = "thing[translations][#{I18n.locale}][#{key}]" if translatable? && translatable_property?(key)
            attribute_key += '[]' if value.class.include?(::Enumerable)

            Array.wrap(value).each do |v|
              (return_value[key] ||= []).push({ name: attribute_key, value: v.try(:id) || v, text: v.try(:title) || v.try(:name) || v })
            end
          end

          return_value
        end
      end
    end
  end
end
