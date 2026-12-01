# frozen_string_literal: true

module DataCycleCore
  # Operator and attribute selects of the dashboard filters on linked contents: relation_filter,
  # related_to and graph_filter. RELATION_FILTER_TYPES and RELATED_TO_FILTER_TYPES map a one-letter
  # operator to the end of its label key, e.g. 'i' to filter.graph_filter.linked_items_in.contained_in.
  module RelationFilterHelper
    RELATION_FILTER_ALLOWED_TYPES = {
      'items_linked_to' => ['s', 'i', 'p'],
      'linked_items_in' => ['s', 'u', 'i', 'e', 'p', 'b']
    }.freeze

    RELATION_FILTER_TYPES = {
      'i' => 'contained_in',
      'e' => 'not_contained_in',
      'p' => 'exists',
      'b' => 'not_exists',
      's' => 'equal',
      'u' => 'not_equal'
    }.freeze

    RELATED_TO_ALLOWED_TYPES = ['i', 'e', 'p', 'b'].freeze

    RELATED_TO_FILTER_TYPES = {
      'i' => 'related',
      'e' => 'not_related',
      'p' => 'related_exists',
      'b' => 'related_not_exists'
    }.freeze

    # Operators of the relation filter: in or not in a collection, and whether a linked content exists.
    #
    # @param filter_method [String] the selected operator, e.g. 'i'
    # @param thing_filter [Boolean] true when the filter has relation_filter_restrictions, so single
    #   contents can be picked: adds 'equal' ('s') and 'not equal' ('u')
    # @return [ActiveSupport::SafeBuffer] the option tags
    def advanced_relation_filter_options(filter_method, thing_filter: false)
      filter_options = [
        [t('filter.relation_filter.contained_in', locale: active_ui_locale), 'i'],
        [t('filter.relation_filter.not_contained_in', locale: active_ui_locale), 'e'],
        [t('filter.relation_filter.exists', locale: active_ui_locale), 'p'],
        [t('filter.relation_filter.not_exists', locale: active_ui_locale), 'b']
      ]

      if thing_filter
        filter_options.prepend(
          [t('filter.relation_filter.equal', locale: active_ui_locale), 's'],
          [t('filter.relation_filter.not_equal', locale: active_ui_locale), 'u']
        )
      end

      options_for_select(filter_options, filter_method)
    end

    # Operators of the related_to filter, labelled from RELATED_TO_FILTER_TYPES.
    #
    # @param filter_method [String] the selected operator, e.g. 'i'
    # @return [ActiveSupport::SafeBuffer] the option tags
    def related_to_filter_options(filter_method)
      filter_options = RELATED_TO_FILTER_TYPES.slice(*RELATED_TO_ALLOWED_TYPES).map do |k, v|
        [I18n.t("filter.related_to_method.#{v}", locale: active_ui_locale), k]
      end

      options_for_select(filter_options, filter_method)
    end

    # Operators of the graph filter, as far as RELATION_FILTER_ALLOWED_TYPES allows them for its direction.
    #
    # @param filter_method [String] the selected operator, e.g. 'i'
    # @param filter_type [String] 'linked_items_in' or 'items_linked_to'
    # @return [ActiveSupport::SafeBuffer] the option tags
    def advanced_graph_filter_options(filter_method, filter_type)
      filter_options = RELATION_FILTER_TYPES.slice(*RELATION_FILTER_ALLOWED_TYPES[filter_type]).map do |k, v|
        [I18n.t("filter.graph_filter.#{filter_type}.#{v}", locale: active_ui_locale), k]
      end

      options_for_select(filter_options, filter_method)
    end

    # The graph filter's select of link attributes. The graph filter partial loads it by remote render,
    # so RemoteRenderGuard::ALLOWED_FUNCTIONS names this method.
    #
    # @param identifier [String] the filter's form identifier
    # @param filter_name [String] 'linked_items_in' or 'items_linked_to'
    # @param filter_advanced_type [Array<String>, nil] the selected attribute names
    # @return [ActiveSupport::SafeBuffer] the select tag
    def advanced_graph_filter_advanced_type(identifier:, filter_name:, filter_advanced_type:)
      allowed_relations = DataCycleCore::Feature::AdvancedFilter.graph_filter_relations
      thing_template_labels = DataCycleCore::ThingTemplate.translated_property_labels(
        attributes: allowed_relations,
        locale: active_ui_locale,
        count: filter_name == 'linked_items_in' ? 1 : 2,
        specific: filter_name
      )

      inverted_labels = thing_template_labels.map do |k, v|
        [safe_join([graph_filter_icon(v, filter_name).to_str, k]), v, { data: { dc_tooltip: k } }]
      end

      # disable until a use case arises
      # used to filter without relation to a specific attribute
      # inverted_labels.prepend(
      #   [
      #     "<i class=\"fa fa-asterisk graph-filter-attribute-placeholder\" aria-hidden=\"true\"></i> (#{t('filter.graph_filter.placeholder.attribute', locale: active_ui_locale)})",
      #     nil,
      #     { data: { dc_tooltip: t('filter.graph_filter.placeholder.attribute', locale: active_ui_locale) } }
      #   ]
      # )

      select_tag(
        "f[#{identifier}][q]",
        options_for_select(inverted_labels, filter_advanced_type),
        {
          required: true,
          multiple: true,
          class: 'multi-select',
          data: { allow_clear: true }
        }
      )
    end

    # @param key [String] the link attribute's name
    # @param type [String] 'linked_items_in' or 'items_linked_to', which picks the icon's direction
    # @return [ActiveSupport::SafeBuffer] the icon of a graph filter's link attribute
    def graph_filter_icon(key, type)
      icon_type = type == 'linked_items_in' ? 'type-linked' : 'type-linked-inverse'
      tag.i(class: "dc-type-icon property-icon #{icon_type} key-#{key}", data: { dc_tooltip: key })
    end
  end
end
