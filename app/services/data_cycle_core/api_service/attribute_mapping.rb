# frozen_string_literal: true

module DataCycleCore
  module ApiService
    # Maps the API's filter keys and attribute names onto the query methods, content properties and
    # advanced attribute paths the query expects: filter[attribute][dct:modified] becomes date_range on
    # updated_at. Mixed into ApiService, so parameter_path still resolves.
    module AttributeMapping
      def transform_values_for_query(value, key)
        return { 'from' => value[:min], 'until' => value[:max] } if advanced_attribute_type_by_path(key) == 'date'
        return { 'text' => value.values.first } if advanced_attribute_type_by_path(key) == 'string' && value&.values&.first.present?

        value
      end

      def query_method_mapping(key, value = nil)
        return 'date_range' if API_DATE_RANGE_ATTRIBUTES.include?(key)
        return 'in_schedule' if API_SCHEDULE_ATTRIBUTES.include?(key)
        return 'within_box' if key == :box
        return 'geo_radius' if key == :perimeter
        return 'geo_within_classification' if key == :shapes
        return 'within_shape' if key == :geoShape
        return 'equals_advanced_slug' if key == :slug
        return 'equals_advanced_attributes' if ['numeric', 'boolean'].include?(advanced_attribute_type_by_path(key))
        return "#{value.keys.first}_advanced_attributes" if advanced_attribute_key_by_path(key).present?

        key.to_s
      end

      def api_to_property_name(api_name)
        api_name.to_s.delete_prefix('dc:').delete_prefix('dcls:').underscore_blanks
      end

      def api_advanced_attribute_mapping(api_name)
        q1 = DataCycleCore::ContentProperties.where(api_name:, advanced_search: true).distinct
        q2 = DataCycleCore::ContentProperties
          .where(property_name: api_to_property_name(api_name), advanced_search: true).distinct # in case linked filters are used with actual property names (location vs content_locatin)

        q1.pluck(:property_name).presence || q2.pluck(:property_name)
      end

      def api_attribute_mapping(api_name, property_type)
        q1 = DataCycleCore::ContentProperties.where(api_name:, property_type:).distinct
        q2 = DataCycleCore::ContentProperties
          .where(property_name: api_to_property_name(api_name), property_type:).distinct # in case linked filters are used with actual property names (location vs content_locatin)

        q1.pluck(:property_name).presence || q2.pluck(:property_name)
      end

      def api_advanced_attribute_type(api_name)
        q1 = DataCycleCore::ContentProperties
          .where(api_name:, advanced_search: true).distinct
        q2 = DataCycleCore::ContentProperties
          .where(property_name: api_to_property_name(api_name), advanced_search: true)
          .distinct

        q1.pluck(:property_type).presence || q2.pluck(:property_type)
      end

      def property_name_mapping(p_name)
        property_name = api_to_property_name(p_name)
        DataCycleCore::ContentProperties.exists?(property_name:) ? property_name : nil
      end

      def advanced_attribute_type_by_path(path)
        key = advanced_attribute_key_by_path(path)
        return if key.blank?

        DataCycleCore::ApiService.additional_advanced_attributes[key]&.dig('type') ||
          api_advanced_attribute_type(key)&.first
      end

      def attribute_path_mapping(attribute_key)
        if attribute_key == :'dct:modified'
          'updated_at'
        elsif attribute_key == :'dc:touched'
          'cache_valid_since'
        elsif attribute_key == :'dct:created'
          'created_at'
        elsif attribute_key.in?(API_SCHEDULE_ATTRIBUTES)
          'absolute'
        else
          advanced_attribute_key_by_path(attribute_key)
        end
      end

      def advanced_attribute_key_by_path(path)
        key = path.to_s.underscore

        return key if DataCycleCore::ApiService.additional_advanced_attributes[key].present?

        DataCycleCore::ApiService.additional_advanced_attributes.each do |k, v|
          return k if v.is_a?(Hash) && v['path'].to_s == path.to_s
        end

        return if path.to_s.include?('_')

        api_advanced_attribute_mapping(path).first
      end

      def get_attribute_name_by_api_name(api_name, key_path, property_type)
        attribute_names = api_attribute_mapping(api_name, property_type)
        return attribute_names if attribute_names.present?

        raise DataCycleCore::Error::Api::BadRequestError.new({
          parameter_path: parameter_path(key_path + [api_name]),
          type: 'invalid_parameter',
          detail: 'attribute is unknown'
        }), 'API Bad Request Error'
      end
    end
  end
end
