# frozen_string_literal: true

module DataCycleCore
  module ApiHelper
    include DataHashHelper
    include ContentHelper
    include FlatGraphHelper
    include TranslatedValueHelper

    API_DEFAULT_ATTRIBUTES = ['@id', '@type'].freeze

    delegate :api_plain_context, to: 'DataCycleCore::ApiRenderer::ThingRendererV4'

    def render_api_attribute(key:, definition:, value:, parameters: {}, content: nil, scope: :api)
      return if definition['type'] == 'classification' && !definition['universal'] && !DataCycleCore::ClassificationService.visible_classification_tree?(definition['tree_label'], scope.to_s)

      api_property_definition = api_definition(definition)
      api_version = @api_version || 2
      partials = if api_version == 4

                   [
                     "#{definition&.dig('type')&.underscore}_#{key.underscore}",
                     definition.dig('features', 'overlay', 'overlay_for')&.then { |overlay_for| "#{definition&.dig('type')&.underscore}_#{overlay_for.underscore}" },
                     (api_property_definition&.dig('partial').present? ? "#{definition&.dig('type')&.underscore}_#{api_property_definition&.dig('partial')&.underscore}" : ''),
                     api_property_definition&.dig('partial')&.underscore,
                     definition['type'].underscore,
                     'default'
                   ].compact_blank
                 else
                   [
                     "#{definition['type'].underscore}_#{key.underscore}",
                     "#{definition['type'].underscore}_#{api_property_definition&.dig('partial')&.underscore}",
                     "#{definition['type'].underscore}_#{definition.dig('validations', 'format')&.underscore}",
                     definition['type'].underscore,
                     'default'
                   ].compact_blank
                 end

      api_partials = partials.dup.map { |p| "data_cycle_core/api/v#{api_version}/api_base/attributes/#{p}" }
      if @api_subversion.present?
        subversion_partials = partials.dup.map { |p| "data_cycle_core/api/v#{api_version}/#{@api_subversion}/api_base/attributes/#{p}" }
        api_partials = subversion_partials + api_partials
      end

      return first_existing_partial(api_partials), parameters.merge({ key:, definition:, value:, content: })
    end

    def first_existing_partial(partials)
      partials.each do |partial|
        next unless lookup_context.exists?(partial, partial.start_with?('data_cycle_core') ? [] : lookup_context.prefixes, true)

        return partial
      end
    end

    def attribute_key(key, definition)
      (api_definition(definition)['name'].presence || key).to_s.camelize(:lower)
    end

    def api_definition(definition, api_version = @api_version, api_context = @api_context)
      return {} if definition[api_context].blank?

      definition[api_context].reject { |k, _v| k.to_s.match?(/v\d+/) }.merge(definition.dig(api_context, "v#{api_version}") || {})
    end

    def attribute_disabled?(definition, api_version = @api_version, api_context = @api_context)
      api_definition(definition, api_version, api_context)['disabled'] || false
    end

    def included_attribute?(name, attribute_list, full_check = true)
      return true if API_DEFAULT_ATTRIBUTES.include?(name)
      return false if attribute_list.blank?
      return true if full_check && full_recursive?(attribute_list)

      attribute_list.pluck(0).intersect?(Array.wrap(name))
    end

    def fields_attribute?(name, attribute_list, full_check = true)
      return true if attribute_wildcard?(attribute_list)

      included_attribute?(name, attribute_list, full_check)
    end

    def included_attribute_not_full?(name, attribute_list)
      included_attribute?(name, attribute_list) && !full_recursive?(attribute_list)
    end

    def attribute_visible?(name, options, full_check = true)
      included_attribute?(name, options[:include], full_check) ||
        fields_attribute?(name, options[:fields], full_check)
    end

    def subtree_for(name, attribute_list)
      return attribute_list if full_recursive?(attribute_list)

      attribute_list.select { |item| item.first == name }.map { |item| item.drop(1) }.compact_blank
    end

    def attribute_wildcard?(attribute_list)
      attribute_list&.pluck(0)&.include?('*')
    end

    # The first entry decides the mode at the level it is asked at; subtree_for hands the list on
    # unchanged, so every level below sees it too.
    #
    # @return [Boolean] whether the list's first entry is the full.recursive mode
    def full_recursive?(attribute_list)
      attribute_list.first&.intersection(['full', 'recursive'])&.size&.==(2)
    end

    # The reserved-mode check: full_recursive? reads the first entry only, but
    # include=name,image.full.recursive reaches the mode one level down and subtree_for hands it on
    # from there.
    #
    # @return [Boolean] whether any entry requests the full.recursive mode, at any depth
    def self.reserves_full_recursive?(attribute_list)
      attribute_list.to_a.any? { |entry| Array.wrap(entry).intersection(['full', 'recursive']).size == 2 }
    end

    def inherit_options(new_options, options)
      new_options ||= {}

      new_options[:ancestor_ids] = options[:ancestor_ids].dup
      new_options[:languages] = options[:languages].dup

      new_options
    end

    def select_attributes(attribute_list)
      Array(attribute_list).filter_map(&:first)
    end

    def serialize_language(language_array)
      language_array.join(',')
    end

    def in_language?(content, options)
      (content.embedded? && options[:translatable_embedded]) ||
        content.translatable? ||
        options[:languages].include?(content.first_available_locale.to_s)
    end

    def ordered_api_properties(validation:, type: nil)
      return if validation.nil? || validation['properties'].blank?

      validation['properties']
        .sort_by { |_, prop| prop['sorting'] }
        .filter do |key, prop|
          next false if INTERNAL_PROPERTIES.include?(key) || prop['sorting'].blank?
          next false if type.present? && prop['type'] != type
          next false if attribute_disabled?(prop)

          true
        end
    end

    def api_cache_key(item, language, include_parameters, mode_parameters, api_subversion = nil, full = nil, linked_filter_id = nil, is_linked = false, depth = 0)
      include_params = is_linked ? include_parameters.dup << 'is_linked' : include_parameters
      case item
      when DataCycleCore::Thing
        "#{item.class.name.underscore}_#{item.id}_#{Array(language).join('_')}_#{@api_version}_depth#{depth}_#{api_subversion}_#{item.updated_at&.iso8601(3)}_#{item.cache_valid_since&.iso8601(3)}_#{include_params&.sort&.join('_')}_#{mode_parameters&.sort&.join('_')}_#{linked_filter_id}"
      when DataCycleCore::Thing::History
        "#{item.class.name.underscore}_#{item.id}_#{Array(language).join('_')}_#{@api_version}_depth#{depth}_#{api_subversion}_#{item.updated_at&.iso8601(3)}_#{item.cache_valid_since&.iso8601(3)}_#{include_params&.sort&.join('_')}_#{mode_parameters&.sort&.join('_')}"
      when DataCycleCore::Concept
        "#{item.class.name.underscore}_#{item.id}_#{Array(language).join('_')}_#{@api_version}_depth#{depth}_#{api_subversion}_#{item.updated_at&.iso8601(3)}_#{include_params.sort.join('_')}_#{mode_parameters&.sort&.join('_')}_#{full}"
      when DataCycleCore::ConceptScheme, DataCycleCore::Schedule
        "#{item.class.name.underscore}_#{item.id}_#{Array(language).join('_')}_#{@api_version}_depth#{depth}_#{api_subversion}_#{item.updated_at&.iso8601(3)}_#{include_params.sort.join('_')}_#{mode_parameters&.sort&.join('_')}_#{full}"
      else
        raise NotImplementedError
      end
    end

    # TODO: add section parameter
    #
    # @param linked_stored_filter [DataCycleCore::StoredFilter, nil] the filter +item+'s linked contents
    #   ran through, named by StoredFilterExtensions::ApiLinkedFilter#linked_contents_cache_key
    def api_v4_cache_key(item, language, include_parameters, field_parameters, api_subversion = nil, _full = nil, linked_stored_filter = nil, classification_trees = [])
      include_params = include_parameters&.sort&.inject([]) { |carrier, param| carrier << param.join('.') }&.join(',')
      field_params = field_parameters&.sort&.inject([]) { |carrier, param| carrier << param.join('.') }&.join(',')
      tree_params = classification_trees&.compact&.sort&.join(',')

      if item.is_a?(DataCycleCore::Thing) || item.is_a?(DataCycleCore::Thing::History)
        add_params = Digest::MD5.hexdigest("include/#{include_params}_fields/#{field_params}_lsf/#{linked_stored_filter&.linked_contents_cache_key}_trees/#{tree_params}_expand_language/#{@expand_language}")
        key = "#{item.class.name.underscore}/#{item.id}_#{Array(language)&.sort&.join(',')}_#{api_subversion}_#{item.updated_at&.iso8601(3)}_#{item.cache_valid_since&.iso8601(3)}_#{add_params}"
      elsif item.is_a?(DataCycleCore::Concept) || item.is_a?(DataCycleCore::ConceptScheme) ||
            item.is_a?(DataCycleCore::Concept::History) || item.is_a?(DataCycleCore::ConceptScheme::History) ||
            item.is_a?(DataCycleCore::Schedule)
        add_params = Digest::MD5.hexdigest("include/#{include_params}_fields/#{field_params}_trees/#{tree_params}_expand_language/#{@expand_language}")
        key = "#{item.class.name.underscore}/#{item.id}_#{Array(language)&.sort&.join(',')}_#{api_subversion}_#{item.updated_at&.iso8601(3)}_#{add_params}"
      else
        raise NotImplementedError
      end

      key
    end

    def api_plain_meta(contents = nil)
      DataCycleCore::ApiRenderer::ThingRendererV4.api_plain_meta(
        contents: contents || @contents,
        collection: @watch_list || @stored_filter,
        permitted_params: @permitted_params
      )
    end

    def api_plain_links(contents = nil)
      DataCycleCore::ApiRenderer::ThingRendererV4.api_plain_links(
        contents: contents || @contents,
        pagination_url: @pagination_url,
        request_method: request.request_method,
        permitted_params: @permitted_params
      )
    end

    def merge_overlay(data, overlay)
      overlay.map { |key, value|
        next if value.blank?

        if key == 'dc:classification'
          data[key] ||= []
          { key => data[key] + value }
        elsif data[key].blank? || !key.in?(['dataCycleProperty', 'additionalProperty'])
          { key => value }
        else
          { key => data[key].reject { |item| item['identifier'].in?(value.pluck('identifier')) } + overlay[key] }
        end
      }.compact_blank.inject(&:merge) || {}
    end

    def geoshape_as_json(geom)
      return if geom.nil?

      key = if geom.is_a?(RGeo::Feature::MultiPolygon) || geom.is_a?(RGeo::Feature::Polygon)
              'polygon'
            elsif geom.is_a?(RGeo::Feature::MultiLineString) || geom.is_a?(RGeo::Feature::LineString)
              'line'
            end

      return if key.nil?

      { key => geom.as_json }
    end

    def build_new_options_object(attribute, options)
      return options if attribute == '@graph'

      new_fields = subtree_for(attribute, options[:fields])
      new_include = subtree_for(attribute, options[:include])

      if options[:field_filter] && new_fields.present?
        new_options = inherit_options({ include: new_include, fields: new_fields, field_filter: options[:field_filter] }, options)
      elsif included_attribute?(attribute, options[:include])
        new_options = inherit_options({ include: new_include, fields: new_fields, field_filter: false }, options)
      else
        new_fields = API_DEFAULT_ATTRIBUTES.zip
        new_options = inherit_options({ include: new_include, fields: new_fields, field_filter: true }, options)
      end

      new_options
    end
  end
end
