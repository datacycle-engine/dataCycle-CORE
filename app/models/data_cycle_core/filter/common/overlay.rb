# frozen_string_literal: true

module DataCycleCore
  module Filter
    module Common
      # The advanced filter on overlay_present (MasterData::Templates::Extensions::Overlay), which
      # Advanced#advanced_attributes dispatches to ahead of the boolean one. The flag is blank where
      # its compute has not run, as in a locale added without an overlay value, and a blank flag
      # counts as false: "Inhalte ohne Overlay" are all contents of a template with overlays that
      # have none. A template without overlays has no flag, and its contents are under neither.
      module Overlay
        # @param value [String, Boolean, Hash, nil] true for the contents with an overlay, false for
        #   those without one, or { bool: } holding it
        # @param attribute_path [String] overlay_present
        # @return [DataCycleCore::Filter::Search]
        def equals_advanced_overlay_present(value = nil, attribute_path = nil)
          advanced_overlay_present(value, attribute_path, true)
        end

        # The negation of #equals_advanced_overlay_present: false for the contents with an overlay.
        #
        # @param value [String, Boolean, Hash, nil] the flag to exclude, or { bool: } holding it
        # @param attribute_path [String] overlay_present
        # @return [DataCycleCore::Filter::Search]
        def not_equals_advanced_overlay_present(value = nil, attribute_path = nil)
          advanced_overlay_present(value, attribute_path, false)
        end

        private

        # @param value [String, Boolean, Hash, nil] the flag to filter by, or { bool: } holding it
        # @param attribute_path [String] overlay_present
        # @param equal [Boolean] whether the flag has to equal value rather than differ from it
        # @return [DataCycleCore::Filter::Search]
        def advanced_overlay_present(value, attribute_path, equal)
          value = value[:bool] if value.is_a?(Hash)
          return self if value.to_s.blank? || attribute_path.blank?

          flag = { attribute_path => [true] }.to_json

          if ActiveModel::Type::Boolean.new.cast(value.to_s) == equal
            advanced_query(sanitize_sql(['searches.advanced_attributes @> ?::jsonb', flag]), attribute_path, true, true)
          else
            advanced_query(sanitize_sql(['things.template_name IN (?) AND NOT COALESCE(searches.advanced_attributes @> ?::jsonb, false)', overlay_present_template_names, flag]), attribute_path, true, true)
          end
        end

        # @return [Array<String>] the templates with overlays, which carry overlay_present
        def overlay_present_template_names
          DataCycleCore::ThingTemplate.cached_schema_scan(:overlay_present_template_names) do
            DataCycleCore::ThingTemplate
              .where("schema -> 'properties' -> ? IS NOT NULL", DataCycleCore::MasterData::Templates::Extensions::Overlay::OVERLAY_PRESENT_PROPERTY_KEY)
              .pluck(:template_name)
          end
        end
      end
    end
  end
end
