# frozen_string_literal: true

module DataCycleCore
  # The workflow cards of the AI cockpit's start page (DataCycleCore::AiCockpitWorkflows), worded the
  # way the aiCockpit prototype words them (apps/web/src/i18n/de.ts). Times show in the instance's
  # time zone.
  module AiCockpitWorkflowsHelper
    # @param trigger [Hash] AiCockpitWorkflows::Card#trigger
    # @return [String] "Mo., 7:00", "Täglich, 5:00", "Zeitplan", "Bei neuem Event" or "Manuell"
    def ai_cockpit_trigger_label(trigger)
      return t("data_cycle_core.ai_cockpit.workflows.trigger.#{trigger[:kind]}") unless trigger.key?(:hour)

      time = format('%<hour>d:%<minute>02d', hour: trigger[:hour], minute: trigger[:minute])
      return t('data_cycle_core.ai_cockpit.workflows.trigger.daily', time:) unless trigger.key?(:day)

      t('data_cycle_core.ai_cockpit.workflows.trigger.weekly', day: t('data_cycle_core.ai_cockpit.time.weekdays')[trigger[:day]], time:)
    end

    # @return [String] the switch's accessible name, e.g. "Zeitplan Wochenbericht aktiv"
    def ai_cockpit_switch_label(card)
      t("data_cycle_core.ai_cockpit.workflows.switch.#{ai_cockpit_switch_kind(card)}", name: card.name)
    end

    # @param active [Boolean] the state the workflow was switched to
    # @return [String] e.g. "Zeitplan von Wochenbericht pausiert"
    def ai_cockpit_switched_label(card, active)
      t("data_cycle_core.ai_cockpit.workflows.switched.#{ai_cockpit_switch_kind(card)}_#{active ? 'on' : 'off'}", name: card.name)
    end

    # The toasts of a run of the card's workflow (javascripts/ai_cockpit/workflow_runs.js), as data
    # attributes of its run button.
    #
    # @return [Hash{Symbol => String}] e.g. toast_started: "Wochenbericht gestartet"
    def ai_cockpit_run_toasts(card)
      [:started, :success, :error, :canceled, :failed, :running].to_h do |key|
        [:"toast_#{key}", t("data_cycle_core.ai_cockpit.workflows.run_toast.#{key}", name: card.name)]
      end
    end

    # A card shows its status as n8n knows it, "Status unbekannt" while n8n does not answer, and
    # "Noch nicht gelaufen" before its first run.
    #
    # @param stale [Boolean] AiCockpitWorkflows::Result#stale
    # @return [Symbol] :success, :error, :running, :canceled, :unknown or :idle
    def ai_cockpit_workflow_status(card, stale:)
      return :unknown if stale

      card.last_execution&.dig(:status) || :idle
    end

    # A card's status: its last run with a short time, what runs since when, or that it never ran.
    #
    # @param status [Symbol] #ai_cockpit_workflow_status
    # @return [String] e.g. "Fehler · heute 5:00", "Läuft seit 11:27" or "Noch nicht gelaufen"
    def ai_cockpit_status_label(card, status)
      label = t("data_cycle_core.ai_cockpit.workflows.status.#{status}")
      started_at = card.last_execution&.dig(:started_at)
      return label unless started_at && status.in?([:success, :error, :canceled, :running])
      return t('data_cycle_core.ai_cockpit.workflows.running_since', time: ai_cockpit_clock(started_at)) if status == :running

      t('data_cycle_core.ai_cockpit.workflows.status_at', status: label, time: ai_cockpit_short_time(started_at))
    end

    # What starts the card's workflow, and whether that is paused.
    #
    # @return [String] "Zeitplan: Mo., 7:00", "Zeitplan pausiert", "Auslöser: bei neuem Event",
    #   "Auslöser pausiert" or "Startet auf Knopfdruck"
    def ai_cockpit_plan_label(card)
      kind = card.trigger[:kind]
      return t('data_cycle_core.ai_cockpit.workflows.plan.manual') if kind == :manual
      return t("data_cycle_core.ai_cockpit.workflows.plan.#{kind}_paused") if card.active == false

      t("data_cycle_core.ai_cockpit.workflows.plan.#{kind}", trigger: ai_cockpit_trigger_label(card.trigger))
    end

    # The link a successful run left (AiCockpitWorkflows::ResultLink) as the card, the toast and the
    # JSON offer it: with its own text, or else "Ergebnis öffnen".
    #
    # @param result_link [Hash, nil] url and label as AiCockpitWorkflows::ResultLink.from returns them
    # @return [Hash, nil] url and label, nil without a link
    def ai_cockpit_result_link(result_link)
      return if result_link.nil?

      { url: result_link[:url], label: result_link[:label] || t('data_cycle_core.ai_cockpit.workflows.result') }
    end

    # The icons of a card, keys of AiCockpitIconsHelper::PHOSPHOR_ICONS: :plan beside what starts it,
    # :switch the pair the switch shows switched on and off, nil for a workflow without a trigger to
    # switch, and :status before its status, a ring for one that never ran.
    #
    # @param status [Symbol] #ai_cockpit_workflow_status
    # @return [Hash{Symbol => Symbol, Array<Symbol>, nil}]
    def ai_cockpit_workflow_icons(card, status)
      kind = card.trigger[:kind]
      {
        plan: { schedule: :calendar, event: :zap, manual: :play }.fetch(kind),
        switch: ({ schedule: [:calendar_check, :calendar_off], event: [:zap, :zap_off] }[kind] unless card.active.nil?),
        status: { success: :check, error: :triangle_alert, running: :loader_circle, canceled: :x, unknown: :question, idle: :circle }[status]
      }
    end

    # @param time [ActiveSupport::TimeWithZone]
    # @return [String] e.g. "7:05"
    def ai_cockpit_clock(time)
      time.in_time_zone.strftime('%-H:%M')
    end

    # The day goes as far as needed: today and tomorrow by name, the weekday within the week, the date
    # beyond, as the prototype's formatWeekdayTime says it.
    #
    # @param time [ActiveSupport::TimeWithZone]
    # @param now [ActiveSupport::TimeWithZone]
    # @return [String] e.g. "Heute 7:00", "Morgen 7:00", "Mo. 7:00" or "12. Okt., 7:00"
    def ai_cockpit_next_run_label(time, now: Time.zone.now)
      time = time.in_time_zone
      clock = ai_cockpit_clock(time)

      case (time.to_date - now.to_date).to_i
      when 0 then t('data_cycle_core.ai_cockpit.time.today_at', time: clock)
      when 1 then t('data_cycle_core.ai_cockpit.time.tomorrow_at', time: clock)
      when 2..6 then t('data_cycle_core.ai_cockpit.time.weekday_at', day: t('data_cycle_core.ai_cockpit.time.weekdays')[time.wday], time: clock)
      else t('data_cycle_core.ai_cockpit.time.date_at', day: time.day, month: t('data_cycle_core.ai_cockpit.time.months')[time.month - 1], time: clock)
      end
    end

    # When the briefing says a workflow ran: today and yesterday by name, the weekday within the week,
    # the date before that, as a failure may be older.
    #
    # @param time [ActiveSupport::TimeWithZone]
    # @param now [ActiveSupport::TimeWithZone]
    # @return [String] e.g. "heute um 5:00", "gestern um 7:00", "am Montag um 7:00" or "am 3. Nov. um 5:00"
    def ai_cockpit_briefing_time(time, now: Time.zone.now)
      time = time.in_time_zone
      clock = ai_cockpit_clock(time)

      case (now.to_date - time.to_date).to_i
      when 0 then t('data_cycle_core.ai_cockpit.briefing.today', time: clock)
      when 1 then t('data_cycle_core.ai_cockpit.briefing.yesterday', time: clock)
      when 2..6 then t('data_cycle_core.ai_cockpit.briefing.weekday', day: l(time.to_date, format: '%A'), time: clock)
      else t('data_cycle_core.ai_cockpit.briefing.date', day: time.day, month: t('data_cycle_core.ai_cockpit.time.months')[time.month - 1], time: clock)
      end
    end

    # A sentence of the briefing, whose workflow leads to its card, or to the workflows tile where its
    # group does not show the card or the sentence counts several; a failure carries a warning sign.
    # A run n8n names no start for, as one it has queued, says no time.
    #
    # @param sentence [AiCockpitWorkflows::Briefing::Sentence]
    # @param workflows [AiCockpitWorkflows::Result] the workflows the sentence speaks of
    # @return [ActiveSupport::SafeBuffer] e.g. "<a …>Wochenbericht</a> ist heute um 7:00 durchgelaufen."
    def ai_cockpit_briefing_sentence(sentence, workflows)
      scope = 'data_cycle_core.ai_cockpit.briefing'
      card = sentence.card
      error = sentence.kind.in?([:failure, :failures])
      href = card && workflows.shown?(card) ? "#ac-workflow-#{card.id}" : '#ac-workflows-title'
      name = card&.name || t("#{scope}.#{sentence.kind}_name", count: sentence.count, number: ai_cockpit_number_word(sentence.count))
      link = link_to(href, class: ['ac-briefing__name', { 'ac-briefing__name--error': error }]) do
        safe_join([(ai_cockpit_icon(:triangle_alert, size: 14, stroke_width: 2.2, class: 'ac-briefing__warning') if error), name].compact)
      end
      started_at = card&.last_execution&.dig(:started_at)
      return t("#{scope}.#{sentence.kind}_html", name: link) unless card
      return t("#{scope}.#{sentence.kind}_untimed_html", name: link) unless started_at

      time = sentence.kind == :running ? ai_cockpit_clock(started_at) : ai_cockpit_briefing_time(started_at)
      t("#{scope}.#{sentence.kind}_html", name: link, time:)
    end

    # The time of a card's last run, short: today and yesterday by name, the weekday within the week,
    # the date before that.
    #
    # @param time [ActiveSupport::TimeWithZone]
    # @param now [ActiveSupport::TimeWithZone]
    # @return [String] e.g. "heute 5:00", "gestern 7:00", "Mo. 7:00" or "3. Nov., 5:00"
    def ai_cockpit_short_time(time, now: Time.zone.now)
      time = time.in_time_zone
      clock = ai_cockpit_clock(time)

      case (now.to_date - time.to_date).to_i
      when 0 then t('data_cycle_core.ai_cockpit.time.today_short', time: clock)
      when 1 then t('data_cycle_core.ai_cockpit.time.yesterday_short', time: clock)
      when 2..6 then t('data_cycle_core.ai_cockpit.time.weekday_short', day: t('data_cycle_core.ai_cockpit.time.weekdays')[time.wday], time: clock)
      else t('data_cycle_core.ai_cockpit.time.date_at', day: time.day, month: t('data_cycle_core.ai_cockpit.time.months')[time.month - 1], time: clock)
      end
    end

    private

    # "Zwei" for 2, as the briefing begins a sentence with it, the digits beyond twelve
    def ai_cockpit_number_word(count)
      t('data_cycle_core.ai_cockpit.briefing.numbers')[count.to_i] || count.to_s
    end

    def ai_cockpit_switch_kind(card)
      card.trigger[:kind] == :schedule ? :schedule : :event
    end
  end
end
