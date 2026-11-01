# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class AiCockpitWorkflowsHelperTest < ActionView::TestCase
    include DataCycleCore::AiCockpitWorkflowsHelper

    def card(trigger, last_execution: nil)
      AiCockpitWorkflows::Card.new(id: 'w1', name: 'Wochenbericht', description: nil, trigger:, active: true, runnable: true, scheduled_at: nil, last_execution:)
    end

    test 'the trigger reads as the prototype words it' do
      labels = [
        { kind: :schedule, day: 1, hour: 7, minute: 0 },
        { kind: :schedule, hour: 5, minute: 5 },
        { kind: :schedule },
        { kind: :event },
        { kind: :manual }
      ].map { |trigger| ai_cockpit_trigger_label(trigger) }

      assert_equal ['Mo., 7:00', 'Täglich, 5:05', 'Zeitplan', 'Bei neuem Event', 'Manuell'], labels
    end

    test 'the switch is named after what it pauses' do
      assert_equal 'Zeitplan Wochenbericht aktiv', ai_cockpit_switch_label(card({ kind: :schedule }))
      assert_equal 'Auslöser Wochenbericht aktiv', ai_cockpit_switch_label(card({ kind: :event }))
      assert_equal 'Zeitplan von Wochenbericht pausiert', ai_cockpit_switched_label(card({ kind: :schedule }), false)
      assert_equal 'Auslöser von Wochenbericht aktiviert', ai_cockpit_switched_label(card({ kind: :event }), true)
    end

    test "a run's toasts name the workflow" do
      toasts = ai_cockpit_run_toasts(card({ kind: :schedule }))

      assert_equal [:toast_started, :toast_success, :toast_error, :toast_canceled, :toast_failed, :toast_running], toasts.keys
      assert_equal ['Wochenbericht gestartet', 'Wochenbericht mit Fehler beendet'], toasts.values_at(:toast_started, :toast_error)
    end

    test 'the status is unknown while stale and ready before the first run' do
      ran = card({ kind: :manual }, last_execution: { id: '1', status: :success, started_at: Time.current })

      assert_equal [:success, :unknown, :idle], [ai_cockpit_workflow_status(ran, stale: false), ai_cockpit_workflow_status(ran, stale: true), ai_cockpit_workflow_status(card({ kind: :manual }), stale: false)]
    end

    # the cases of the prototype's formatWeekdayTime, on a Wednesday at 10:00
    test 'the next run names today and tomorrow, the weekday within the week and the date beyond' do
      now = Time.zone.local(2026, 10, 28, 10)
      labels = [now.change(hour: 18, min: 5), now + 1.day, now + 5.days, now + 7.days].map { |time| ai_cockpit_next_run_label(time, now:) }

      assert_equal ['Heute 18:05', 'Morgen 10:00', 'Mo. 10:00', '4. Nov., 10:00'], labels
    end
  end
end
