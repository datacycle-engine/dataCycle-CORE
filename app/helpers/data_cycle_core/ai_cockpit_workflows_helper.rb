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
    # "Bereit" before its first run.
    #
    # @param stale [Boolean] AiCockpitWorkflows::Result#stale
    # @return [Symbol] :success, :error, :running, :canceled, :unknown or :idle
    def ai_cockpit_workflow_status(card, stale:)
      return :unknown if stale

      card.last_execution&.dig(:status) || :idle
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

    private

    def ai_cockpit_switch_kind(card)
      card.trigger[:kind] == :schedule ? :schedule : :event
    end
  end
end
