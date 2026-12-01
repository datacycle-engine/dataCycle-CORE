# frozen_string_literal: true

module DataCycleCore
  module DashboardFilterHelper
    def union_ids_to_value(value)
      return [] if value.blank?

      DataCycleCore::Collection.where(id: value).map { |t| t.to_select_option(active_ui_locale) }
    end

    def thing_ids_to_value(value)
      return [] if value.blank?

      DataCycleCore::Thing.where(id: value)
        .where.not(content_type: 'embedded')
        .includes(:translations)
        .map { |t| t.to_select_option(active_ui_locale) }
    end

    def union_values_to_options(value)
      return if value.blank?

      options_for_select(union_ids_to_value(value).map(&:to_option_for_select), value)
    end

    def thing_values_to_options(value)
      return if value.blank?

      options_for_select(thing_ids_to_value(value).map(&:to_option_for_select), value)
    end

    def relation_filter_items(value, filter_method)
      if filter_method.in?(['i', 'e'])
        union_ids_to_value(value)
      elsif filter_method.in?(['s', 'u'])
        thing_ids_to_value(value)
      end
    end

    def advanced_attribute_filter_options(filter_advanced_type)
      case filter_advanced_type
      when 'string'
        [
          [t('common.is', locale: active_ui_locale), 'i'],
          [t('common.is_not', locale: active_ui_locale), 'e'],
          [t('common.like', locale: active_ui_locale), 's'],
          [t('common.not_like', locale: active_ui_locale), 'u'],
          [t('common.blank', locale: active_ui_locale), 'b'],
          [t('common.present', locale: active_ui_locale), 'p']
        ]
      when 'concept_ids'
        [
          [t('common.has', locale: active_ui_locale), 'i'],
          [t('common.has_not', locale: active_ui_locale), 'e'],
          [t('common.blank', locale: active_ui_locale), 'b'],
          [t('common.present', locale: active_ui_locale), 'p']
        ]
      when 'boolean'
        nil
      else
        [
          [t('common.is', locale: active_ui_locale), 'i'],
          [t('common.is_not', locale: active_ui_locale), 'e']
        ]
      end
    end

    def conditional_filter_accordion(filter_config, &)
      return if filter_config[:filter].blank?

      if filter_config[:collapse]
        tag.div(class: 'accordion filter-collapse', data: { accordion: true, allow_all_closed: true }) do
          tag.div(class: "row accordion-item #{'is-active' if filter_config[:collapse] == 'open'}", data: { accordion_item: true }) do
            tag.section(capture(&), class: 'filters accordion-content', data: { tab_content: true }) +
              tag.a(tag.span(tag.i(class: 'fa fa-chevron-down')), class: 'accordion-title')
          end
        end
      else
        tag.section(capture(&), class: 'filters')
      end
    end

    def in_schedule_filter_options
      DataCycleCore::ApiService::API_SCHEDULE_ATTRIBUTES.except(:schedule)
        .map { |a|
          value = a.to_s.underscore.delete_prefix('dc:')

          [
            I18n.t("schedule.filter_labels.#{value}", default: value, locale: active_ui_locale),
            value
          ]
        }
        .prepend(
          [
            I18n.t(
              'schedule.filter_labels.all',
              exceptions: DataCycleCore::Feature::AdvancedFilter.schedule_filter_exceptions_string(active_ui_locale),
              locale: active_ui_locale
            ),
            nil
          ]
        )
    end

    def in_schedule_filter_title(filter_type, filter_name, filter_title, identifier)
      if filter_type.to_s == 'in_schedule'
        select_tag "f[#{identifier}][n]", options_for_select(in_schedule_filter_options, filter_name)
      else
        tag.span(I18n.t("filter.#{filter_type}", default: filter_title, locale: active_ui_locale))
      end
    end

    def in_schedule_tag_title(filter_type, filter_title, key)
      if filter_type.to_s == 'in_schedule'
        return I18n.t("schedule.filter_labels.#{key}", default: key, locale: active_ui_locale) if key.present?

        I18n.t(
          'schedule.filter_labels.all',
          exceptions: DataCycleCore::Feature::AdvancedFilter.schedule_filter_exceptions_string(active_ui_locale),
          locale: active_ui_locale
        )
      else
        I18n.t("filter.#{filter_type}", default: filter_title, locale: active_ui_locale)
      end
    end

    # Options for the status selector of the export_status filter, shared by the filter partial and
    # its tag group so the two cannot label the same value differently. 'nil' is the sentinel for a
    # sync that never reported a result (see Filter::Common::External#export_status_subquery). The
    # labels are short on purpose: external_connection_states holds full sentences for tooltips
    # ("Es ist ein schwerer Fehler aufgetreten. ..."), which no select option can carry.
    # @return [Array<Array(String, String)>] label/value pairs for options_for_select
    def export_status_filter_options
      (DataCycleCore::ExternalSystemSync::STATUSES + ['nil']).map do |status|
        [t("filter.export_status_options.#{status}", locale: active_ui_locale), status]
      end
    end

    # Options for the system selector of the export_status filter: the systems that can export, plus
    # whichever ids the value already carries. The query filters by the stored id without asking for an
    # export_config (see Filter::Common::External#export_status_subquery), so a system that has since
    # lost its export_config still narrows the result and still gets a chip - dropping its option would
    # let the next submit silently widen the query the operator is looking at.
    # @return [Array<Array(String, String)>] label/value pairs for options_for_select
    def export_status_system_options(selected_ids = nil)
      selected_ids = Array.wrap(selected_ids).compact_blank
      systems = DataCycleCore::ExternalSystem.with_export_config
      systems = systems.or(DataCycleCore::ExternalSystem.where(id: selected_ids)) if selected_ids.present?

      systems.order(:name).map { |e| [e.name_with_types, e.id] }
    end

    # Splits a concept tree into the columns of the dashboard's concept filter dropdown, which shows
    # the roots and, beside them, the children of each concept whose chevron was clicked. A concept that is
    # not assignable is listed only as the way to an assignable child.
    #
    # @param roots [Array<DataCycleCore::Concept>] with their children preloaded down the tree
    # @return [Hash{String, nil => Array<DataCycleCore::Concept>}] the listed children by parent id,
    #   nil holding the roots; a column follows the column holding its parent concept
    def concept_filter_columns(roots)
      columns = {}
      pending = [[nil, roots]]

      until pending.empty?
        parent_id, concepts = pending.shift
        listed = concepts.select { |concept| concept.assignable || concept.children.any?(&:assignable) }
        next if listed.empty?

        columns[parent_id] = listed
        pending.concat(listed.map { |concept| [concept.id, concept.children] })
      end

      columns
    end

    def selected_filter_params(filter, config)
      if filter['c'] == 'uf'
        { buttons: false, container_classes: 'user-force-filter' }
      elsif config[:hidden_filter]&.any?(filter)
        { buttons: 'h', container_classes: 'hidden-filter' }
      elsif filter['c'].in?(['a', 'u'])
        { buttons: 'a', container_classes: 'advanced-tags' }
      elsif filter['c'] == 'p'
        { buttons: false }
      else
        { buttons: 'd' }
      end
    end

    def filter_to_hidden_fields(key, value)
      capture do
        if value.is_a?(::Array)
          value.each do |v|
            concat filter_to_hidden_fields("#{key}[]", v)
          end
        elsif value.is_a?(::Hash)
          value.each do |k, v|
            concat filter_to_hidden_fields("#{key}[#{k}]", v)
          end
        else
          concat hidden_field_tag(key, value)
        end
      end
    end
  end
end
