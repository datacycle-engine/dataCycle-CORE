# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class EventOverlayPeriodTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    def schedule_hash(start_time, rule_type = nil)
      rrules = [{ 'rule_type' => "IceCube::#{rule_type}Rule", 'interval' => '1' }] if rule_type.present?
      [{
        'start_time' => { 'time' => start_time.iso8601, 'zone' => 'Europe/Vienna' },
        'rtimes' => [],
        'duration' => 1.hour.to_i,
        'rrules' => rrules
      }]
    end

    # :full pads a single-digit day ("Samstag,  7. November 2026"), assert_select collapses it.
    def full_date(date)
      I18n.l(date, format: :full, locale: I18n.locale).squish
    end

    setup do
      sign_in(User.find_by(email: 'tester@datacycle.at'))
    end

    test 'detail header shows the override schedule instead of the original' do
      event = create_content('EventNewOverlay', { name: 'Overlay Event', event_schedule: schedule_hash(Time.zone.now.beginning_of_day), event_schedule_override: schedule_hash(1.day.from_now.beginning_of_day) })

      get thing_path(event)

      assert_response :success
      assert_select '.detail-header .event_period', text: /#{full_date(Date.current + 1)}/
      assert_select '.detail-header .event_period', text: /#{full_date(Date.current)}/, count: 0
    end

    test 'detail header spans the original and the add schedule' do
      event = create_content('EventNewOverlay', { name: 'Overlay Event', event_schedule: schedule_hash(Time.zone.now.beginning_of_day), event_schedule_add: schedule_hash(2.days.from_now.beginning_of_day) })

      get thing_path(event)

      assert_response :success
      assert_select '.detail-header .event_period', text: /#{full_date(Date.current)}.*#{full_date(Date.current + 2)}/m
    end

    test 'detail header shows no end for an open-ended override instead of the original end' do
      event = create_content('EventNewOverlay', { name: 'Overlay Event', event_schedule: schedule_hash(Time.zone.now.beginning_of_day), event_schedule_override: schedule_hash(1.day.from_now.beginning_of_day, 'Weekly') })

      get thing_path(event)

      assert_response :success
      assert_select '.detail-header .event_period', text: /#{full_date(Date.current + 1)}/
      assert_select '.detail-header .event_period', text: /#{I18n.t('terms.until', locale: I18n.locale)}/, count: 0
    end

    test 'dashboard tile shows the override schedule instead of the original' do
      create_content('EventNewOverlay', { name: 'Overlay Event', event_schedule: schedule_hash(Time.zone.now.beginning_of_day), event_schedule_override: schedule_hash(1.day.from_now.beginning_of_day) })

      get root_path, params: { language: ['de'] }

      assert_response :success

      results = deferred_results

      assert_select results, '.event-period .date', text: /#{I18n.l(Date.current + 1, locale: I18n.locale)}/
      assert_select results, '.event-period .date', text: /#{I18n.l(Date.current, locale: I18n.locale)}/, count: 0
    end
  end
end
