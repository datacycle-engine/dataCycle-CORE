# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class AiCockpitWorkflowsHelperTest < ActionView::TestCase
    include DataCycleCore::AiCockpitWorkflowsHelper
    include DataCycleCore::AiCockpitIconsHelper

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

    test 'the briefing says when today and yesterday by name, and the weekday before' do
      now = Time.zone.local(2026, 11, 18, 9)

      assert_equal ['heute um 5:00', 'gestern um 7:00', 'am Montag um 7:00'], [
        ai_cockpit_briefing_time(Time.zone.local(2026, 11, 18, 5), now:),
        ai_cockpit_briefing_time(Time.zone.local(2026, 11, 17, 7), now:),
        ai_cockpit_briefing_time(Time.zone.local(2026, 11, 16, 7), now:)
      ]
    end

    test "a card's status names its last run with a short time, and its plan what starts it" do
      now = Time.zone.local(2026, 11, 18, 9)
      card = ->(trigger, active, status = nil, started_at = nil) { DataCycleCore::AiCockpitWorkflows::Card.new(id: 'w1', name: 'Wochenbericht', description: nil, trigger:, active:, runnable: true, scheduled_at: nil, last_execution: status && { id: '1', status:, started_at: }) }

      travel_to(now) do
        assert_equal 'Erfolgreich · heute 7:00', ai_cockpit_status_label(card.call({ kind: :manual }, nil, :success, now.change(hour: 7)), :success)
        assert_equal 'Fehler · gestern 5:00', ai_cockpit_status_label(card.call({ kind: :manual }, nil, :error, now.change(hour: 5) - 1.day), :error)
        assert_equal 'Fehler · Mo. 5:00', ai_cockpit_status_label(card.call({ kind: :manual }, nil, :error, now.change(hour: 5) - 2.days), :error)
        assert_equal 'Läuft seit 8:51', ai_cockpit_status_label(card.call({ kind: :manual }, nil, :running, now - 9.minutes), :running)
        assert_equal 'Noch nicht gelaufen', ai_cockpit_status_label(card.call({ kind: :manual }, nil), :idle)
        assert_equal 'Status unbekannt', ai_cockpit_status_label(card.call({ kind: :manual }, nil, :success, now), :unknown)
      end

      assert_equal ['Zeitplan: Mo., 7:00', 'Zeitplan pausiert', 'Auslöser: bei neuem Event', 'Auslöser pausiert', 'Startet auf Knopfdruck'], [
        ai_cockpit_plan_label(card.call({ kind: :schedule, day: 1, hour: 7, minute: 0 }, true)),
        ai_cockpit_plan_label(card.call({ kind: :schedule, day: 1, hour: 7, minute: 0 }, false)),
        ai_cockpit_plan_label(card.call({ kind: :event }, true)),
        ai_cockpit_plan_label(card.call({ kind: :event }, false)),
        ai_cockpit_plan_label(card.call({ kind: :manual }, nil))
      ]
    end

    test 'a run beyond the week names its date, on the card and in the briefing' do
      now = Time.zone.local(2026, 11, 16, 9)
      time = Time.zone.local(2026, 11, 3, 5)

      assert_equal '3. Nov., 5:00', ai_cockpit_short_time(time, now:)
      assert_equal 'am 3. Nov. um 5:00', ai_cockpit_briefing_time(time, now:)
    end

    test "the briefing's sentences link a workflow to its card, or several to the tile, and do without a time n8n left out" do
      now = Time.zone.local(2026, 11, 16, 11, 40)
      card = lambda do |id, status, started_at|
        DataCycleCore::AiCockpitWorkflows::Card.new(id:, name: "Workflow #{id}", description: nil, trigger: { kind: :manual }, active: nil, runnable: true, scheduled_at: nil, last_execution: { id: '1', status:, started_at: })
      end
      shown = [card.call('ran', :running, now - 13.minutes), card.call('new', :running, nil), card.call('broke', :error, nil), card.call('ok', :success, now - 1.hour)]
      hidden = card.call('hidden', :success, now - 2.hours)
      workflows = DataCycleCore::AiCockpitWorkflows::Result.new(groups: [DataCycleCore::AiCockpitWorkflows::Group.new(kind: :own, own: true, cards: shown + [hidden])], fetched_at: now, stale: false)
      sentence = DataCycleCore::AiCockpitWorkflows::Briefing::Sentence
      say = ->(*args, **kwargs) { Nokogiri::HTML5.fragment(travel_to(now) { ai_cockpit_briefing_sentence(sentence.new(*args, **kwargs), workflows) }) }

      running = say.call(kind: :running, card: shown.first)

      assert_equal ['Workflow ran läuft seit 11:27.', '#ac-workflow-ran'], [running.text, running.at_css('a')['href']]
      assert_equal 'Workflow new läuft gerade.', say.call(kind: :running, card: shown.second).text
      assert_equal 'Workflow broke ist fehlgeschlagen.', say.call(kind: :failure, card: shown.third).text

      failures = say.call(kind: :failures, count: 2)

      assert_equal ['2 Workflows sind zuletzt fehlgeschlagen.', '#ac-workflows-title'], [failures.text, failures.at_css('a.ac-briefing__name--error')['href']]
      assert_equal 'Zwei Workflows sind am Wochenende gelaufen, alle ohne Fehler.', say.call(kind: :weekend, count: 2).text
      # beyond the four its group shows the card has no place on the page to lead to
      assert_equal '#ac-workflows-title', say.call(kind: :success, card: hidden).at_css('a')['href']
    end
  end
end
