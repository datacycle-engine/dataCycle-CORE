# frozen_string_literal: true

module DataCycleCore
  module Feature
    class AdvancedFilter < Base
      FILTERS_WITH_VALUE_IN_N = ['concept_ids', 'date_range', 'advanced_attributes', 'boolean'].freeze

      def all_filters_by_locale(locale, filter = nil)
        return [] if !enabled? || locale.blank?

        @all_filters_by_locale ||= Hash.new do |h, key|
          h[key] = Rails.cache.fetch("#{cache_key_base}_all_filters_by_locale_#{key}") do
            configuration.except(:enabled, :config).reduce([]) do |acc, (k, v)|
              acc.concat(try(k.to_sym, key, v) || default(key, k.to_s, v) || [])
            end
          end
        end

        filters = @all_filters_by_locale[locale.to_sym]
        filters = filters.select { |k, v, data| filter.call(k, v, data) } if filter.present?
        filters
      end

      # Returns all filters_types with advanced type
      def all_filters_with_advanced_type
        return @all_filters_with_advanced_type if defined? @all_filters_with_advanced_type

        @all_filters_with_advanced_type = Rails.cache.fetch("#{cache_key_base}_all_filters_with_advanced_type") do
          all_filters_by_locale(I18n.default_locale)
            .select { |(_k, _v, data)| data.dig(:data, :advancedType).present? }
            .pluck(1)
            .uniq
        end
      end

      def filter_requires_n_for_comparison?(filter)
        filter['t']&.in?(FILTERS_WITH_VALUE_IN_N) ||
          (filter['t'] == 'geo_filter' && filter['q'] == 'geo_within_classification')
      end

      def all_available_filters(user, view_type, filter = nil)
        return [] unless enabled? && !user.nil?

        filters = all_filters_by_locale(user.ui_locale, filter)

        allowed_filters(filters, user, view_type)
      end

      def allowed_filters(filters, user, view_type)
        filters.select { |k, v, data| user&.can?(:advanced_filter, view_type.to_sym, k, v, data) }
      end

      def available_filters(user, view_type)
        all_available_filters(user, view_type)
          .sort_by { |v| v[0] }
          .group_by { |f| f[1] }
          .transform_keys { |k| I18n.t("filter_groups.#{k}", default: k, locale: user.ui_locale) }
      end

      def available_visible_filters(user, view_type, filter_config)
        return [] unless enabled? && !user.nil? && filter_config.is_a?(Array)

        filters = []

        filter_config.each do |filter|
          k, v = filter.first
          filters.concat(try(k.to_sym, user.ui_locale, v) || default(user.ui_locale, k.to_s, v) || [])
        end

        allowed_filters(filters, user, view_type).reverse
      end

      def self.advanced_attribute_tree_label(specific_type)
        configuration.dig('advanced_attributes', specific_type, 'tree_label')
      end

      def self.available_advanced_attribute_filters
        return {} unless enabled?

        configuration['advanced_attributes'] || {}
      end

      def concept_ids(locale, value)
        return [] unless value

        query = DataCycleCore::ConceptScheme.all
        query = query.where(name: value) if value.is_a?(Array)
        query.map do |c|
          [
            I18n.t("filter.concept_ids.#{c.name.underscore_blanks}", default: I18n.t("filter.#{c.name.underscore_blanks}", default: c.name, locale:), locale:),
            'concept_ids',
            { data: { name: c.name, visible: c.visible?('filter') } }
          ]
        end
      end

      def relation_filter(locale, value)
        return [] unless value.is_a?(Hash)

        value.filter_map do |k, v|
          next unless v

          [
            I18n.t("filter.relation_filter.#{k.underscore_blanks}", default: I18n.t("filter.#{k.underscore_blanks}", default: k.capitalize, locale:), locale:),
            'relation_filter',
            { data: { name: k, advancedType: v.is_a?(::Hash) ? v['attribute'] : v } }
          ]
        end
      end

      def relation_filter_inv(locale, value)
        return [] unless value.is_a?(Hash)

        value.filter_map do |k, v|
          next unless v

          [
            I18n.t("filter.relation_filter_inv.#{k.underscore_blanks}", default: I18n.t("filter.#{k.underscore_blanks}", default: k.capitalize, locale:), locale:),
            'relation_filter_inv',
            { data: { name: k, advancedType: v.is_a?(::Hash) ? v['attribute'] : v } }
          ]
        end
      end

      def graph_filter(locale, value)
        return [] unless value.is_a?(::Hash)

        return [] unless DataCycleCore::ContentContent::Link.any?

        value.slice('items_linked_to', 'linked_items_in').filter_map do |k, v|
          next unless v

          [
            I18n.t("filter.graph_filter.dropdown_text.#{k.underscore_blanks}", default: k.capitalize, locale:),
            'graph_filter',
            { data: { name: k } }
          ]
        end
      end

      def union_filter_ids(locale, value)
        return [] unless value

        [
          [
            I18n.t('filter.union_filter_ids', collections: DataCycleCore::WatchList.model_name.human(count: 2, locale:), default: 'union_filter_ids'.capitalize, locale:),
            'union_filter_ids',
            { data: { name: 'union_filter_ids'.capitalize } }
          ]
        ]
      end

      def geo_filter(locale, value)
        if value.is_a?(Hash)
          value_arr = []
          value.each do |k, v|
            if v.is_a?(Array)
              v.map do |c|
                value_arr << [
                  I18n.t("filter.geo_filter.#{c.underscore_blanks}", default: I18n.t("filter.#{c.underscore_blanks}", default: c, locale:), locale:),
                  'geo_filter',
                  { data: { name: c, advancedType: k } }
                ]
              end
            elsif v
              value_arr << [
                I18n.t("filter.geo_filter.#{k.underscore_blanks}", default: I18n.t("filter.#{k.underscore_blanks}", default: k.capitalize, locale:), locale:),
                'geo_filter',
                { data: { name: k, advancedType: k } }
              ]
            end
          end
          value_arr
        else
          []
        end
      end

      def date_range(locale, value)
        case value
        when 'all'
          ['created_at', 'updated_at'].map do |c|
            [
              I18n.t("filter.date_range.#{c.underscore_blanks}", default: I18n.t("filter.#{c.underscore_blanks}", default: c, locale:), locale:),
              'date_range',
              { data: { name: c } }
            ]
          end
        when Hash
          value.keys.map do |c|
            [
              I18n.t("filter.date_range.#{c.to_s.underscore_blanks}", default: I18n.t("filter.#{c.to_s.underscore_blanks}", default: c, locale:), locale:),
              'date_range',
              { data: { name: c } }
            ]
          end
        when Array
          value.map do |c|
            [
              I18n.t("filter.date_range.#{c.underscore_blanks}", default: I18n.t("filter.#{c.underscore_blanks}", default: c, locale:), locale:),
              'date_range',
              { data: { name: c } }
            ]
          end
        else
          []
        end
      end

      def boolean(locale, value = [])
        value = [{ 'duplicate_candidates' => { 'depends_on' => 'DataCycleCore::Feature::DuplicateCandidate' } }] if value == 'all'

        value.presence&.filter_map do |c|
          if c.is_a?(::Hash)
            next if c.values.first['depends_on'].present? && !c.values.first['depends_on'].safe_constantize&.enabled?

            c = c.keys.first
          end

          [
            I18n.t("filter.boolean.#{c.underscore_blanks}", default: I18n.t("filter.#{c.underscore_blanks}", default: c, locale:), locale:),
            'boolean',
            { data: { name: c } }
          ]
        end || []
      end

      def related_through_attribute(locale, value)
        return [] unless value.is_a?(Hash)

        value.filter_map do |k, v|
          next unless v

          [
            I18n.t("filter.related_through_attribute.#{k.underscore_blanks}", default: k.capitalize, locale:),
            'related_through_attribute',
            { data: { name: k, advancedType: v.is_a?(::Hash) ? v['attribute'] : v } }
          ]
        end
      end

      # The similarity filters of the imageFinderPixie (#47880), offered while the feature they depend
      # on is on: "Ähnlich zu" an image, picked by title or id (filters/_similar_to), and "Bilder zu" a
      # search term, the advanced type query (filters/_similar_to_query).
      #
      # @param locale [Symbol, String]
      # @param value [Hash, Boolean, nil] the filter's configuration, as #default reads it
      # @return [Array<Array>] the menu entries
      def similar_to(locale, value)
        image = default(locale, 'similar_to', value)
        return image if image.empty?

        image + [[I18n.t('filter.similar_to_query', locale:), 'similar_to', { data: { name: 'Similar_to_query', advancedType: 'query' } }]]
      end

      def default(locale, key, value)
        return [] if value.is_a?(::Hash) && value[:depends_on].present? && !value[:depends_on].safe_constantize&.enabled?
        return [] unless value

        [
          [
            I18n.t("filter.#{key.underscore_blanks}", default: key.capitalize, locale:),
            key,
            { data: { name: key.capitalize } }
          ]
        ]
      end

      def user(locale, value)
        return [] unless value

        value.filter_map do |k, v|
          next unless v

          [
            I18n.t("filter.user.#{k.underscore_blanks}", default: I18n.t("filter.#{k.underscore_blanks}", default: k.capitalize, locale:), locale:),
            'user',
            { data: { name: k, advancedType: k } }
          ]
        end
      end

      def advanced_attributes(locale, value)
        return [] unless value

        value.filter_map do |k, v|
          next if v.is_a?(::Hash) && v[:depends_on].present? && !v[:depends_on].safe_constantize&.enabled?

          [
            I18n.t("filter.advanced_attributes.#{k.underscore_blanks}", default: I18n.t("filter.#{k.underscore_blanks}", default: k, locale:), locale:),
            'advanced_attributes',
            { data: { name: k, advancedType: v['type'] } }
          ]
        end
      end

      def inactive_things(locale, value)
        return [] unless value

        value.filter_map do |k, v|
          next unless v

          [
            I18n.t("filter.in_schedule_types.#{k.underscore_blanks}", default: k, locale:),
            'inactive_things',
            { data: { name: k, advancedType: k } }
          ]
        end
      end

      def in_schedule(locale, value)
        return [] unless value

        value.filter_map do |k, v|
          next unless v

          [
            I18n.t("filter.in_schedule_types.#{k.underscore_blanks}", default: k, locale:),
            'in_schedule',
            { data: { name: k, advancedType: k } }
          ]
        end
      end

      def validity_period(locale, value)
        return [] unless value

        value.filter_map do |k, v|
          next unless v

          [
            I18n.t("filter.in_schedule_types.#{k.underscore_blanks}", default: k, locale:),
            'validity_period',
            { data: { name: k, advancedType: k } }
          ]
        end
      end

      def offer_period(locale, value)
        return [] unless value

        value.filter_map do |k, v|
          next unless v

          [
            I18n.t("filter.in_schedule_types.#{k.underscore_blanks}", default: k, locale:),
            'offer_period',
            { data: { name: k, advancedType: k } }
          ]
        end
      end

      def always_visible?
        !!configuration.dig(:config, :visible)
      end

      def self.schedule_filter_exceptions
        Array.wrap(configuration.dig(:config, :schedule_exceptions))
      end

      def self.schedule_filter_exceptions_string(locale)
        schedule_filter_exceptions
          &.map { |e| I18n.t("schedule.filter_labels.#{e}", locale:) }
          &.join(', ')
      end

      def self.relation_filter_restrictions(type, name)
        return unless configuration.dig(type, name).is_a?(::Hash)

        configuration.dig(type, name, 'filter')
      end

      def graph_filter_restrictions(type, name)
        return unless configuration.dig(type, name).is_a?(::Hash)

        configuration.dig(type, name, 'filter')
      end

      def self.graph_filter_relations_query(relations: nil)
        query = DataCycleCore::ContentContent::Link
          .includes(:content_a, :content_b)
          .distinct.where.not(relation: nil)
          .where.not(content_a: { content_type: 'embedded' })
          .where.not(content_b: { content_type: 'embedded' })

        query = query.where(relation: relations) if relations.present?

        query
      end

      def self.grouped_graph_filter_relations(query)
        query
          .pluck('content_content_links.relation, content_a.template_name')
          .group_by(&:first)
          .transform_values { |v| v.map(&:second).uniq }
      end

      def self.graph_filter_relations
        query = graph_filter_relations_query
        grouped_graph_filter_relations(query)
      end

      def self.selected_graph_filter_relations(relations: nil)
        return [] if relations.blank?

        query = graph_filter_relations_query(relations: relations)
        grouped_graph_filter_relations(query)
      end

      # Keyed on every feature's configuration, not only this one's: a filter that depends_on a
      # feature is offered only while that feature is on (#default, #boolean, #advanced_attributes),
      # and switching one takes a restart, which Rails.cache outlives. The concept_ids list follows the
      # cache version of all concept schemes, their count and latest updated_at in microseconds: imports
      # no longer touch every scheme, so a destroyed one has to move the key by the count (Redmine #53007).
      #
      # @return [String]
      def cache_key_base
        cache_key = "#{feature_path}_#{Digest::SHA2.hexdigest([configuration, DataCycleCore.features].to_json)}"
        cache_key += "_#{DataCycleCore::ConceptScheme.all.cache_version}" if configuration['concept_ids']
        cache_key += "_#{DataCycleCore::ContentContent::Link.any?}" if configuration['graph_filter']
        cache_key
      end
    end
  end
end
