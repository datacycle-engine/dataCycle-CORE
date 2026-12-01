# frozen_string_literal: true

module DataCycleCore
  module ThingHelper
    def async_thing_select_options(value, template_filter = true)
      return options_for_select([]) if value.blank?

      value = Array.wrap(value)

      options_for_select(
        value.map do |c|
          [
            "#{"<b>#{c.template_name}</b>: " unless template_filter}#{I18n.with_locale(c.first_available_locale) { c.title }} (#{c.translated_locales.join(', ')})",
            c.id,
            {
              title: "#{"#{c.template_name}: " unless template_filter}#{I18n.with_locale(c.first_available_locale) { c.title }} (#{c.translated_locales.join(', ')})",
              class: "#{c.template_name.underscore_blanks} #{c.schema_type&.underscore_blanks}"
            }
          ]
        end,
        value.pluck(:id)
      )
    end

    def content_warning_class(content)
      css_classes = []

      if content.hard_content_warnings?
        css_classes.push('content-alert', 'alert')
      elsif content.soft_content_warnings?
        css_classes.push('content-warning', 'warning')
      end

      if content.highlight_hard_content_warnings?
        css_classes.push('content-alert', 'hard-highlight')
      elsif content.highlight_soft_content_warnings?
        css_classes.push('content-warning', 'soft-highlight')
      end

      css_classes.uniq.join(' ')
    end

    def content_warning_text(content)
      safe_join(content.content_warnings.map { |w| DataCycleCore::LocalizationService.translate_and_substitute(w, active_ui_locale) }, tag.br)
    end

    def content_tile_class(content, type = 'grid')
      css_classes = ["#{type}-item", 'data-cycle-object']

      return css_classes.join(' ') if content.nil?

      css_classes << content.template_name.underscore_blanks if content.respond_to?(:template_name)
      css_classes << Feature::TileBorderColor.class_string(content)
      css_classes << thing_content_score_class(content)

      css_classes.compact_blank.join(' ')
    end

    # The dates the detail header and the tiles print as "von ... bis ...". The stored
    # start_date/end_date are computed from the original schedule only, so a template whose
    # start_date derives from an overlay-capable schedule (the tourism Event's event_schedule) takes
    # them from the effective schedule, event_schedule_overlay: an override replaces the original,
    # an add extends it. An override without an end leaves end_date nil on purpose, rather than
    # pairing the override's start with the original's end.
    #
    # @param content [DataCycleCore::Content::Content]
    # @return [Array(ActiveSupport::TimeWithZone, ActiveSupport::TimeWithZone)] start and end date, each may be nil
    def event_period_dates(content)
      schedule_key = content.properties_for('start_date')&.dig('compute', 'parameters')&.first

      return [content.try(:start_date), content.try(:end_date)] unless schedule_key.present? && content.properties_for(schedule_key)&.dig('features', 'overlay', 'allowed')

      parameters = [schedule_key + DataCycleCore::MasterData::Templates::Extensions::Overlay::VIRTUAL_OVERLAY_POSTFIX]

      [
        DataCycleCore::Utility::Virtual::Schedule.start_date(virtual_parameters: parameters, content:),
        DataCycleCore::Utility::Virtual::Schedule.end_date(virtual_parameters: parameters, content:)
      ]
    end
  end
end
