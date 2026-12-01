# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ScheduleSearchTest < DataCycleCore::TestCases::ActiveSupportTestCase
    def schedule_hash(start_time, rule_type = nil, until_date = nil, validations = nil)
      rrule_values = [{ 'rule_type' => "IceCube::#{rule_type.classify}Rule", 'interval' => '1', 'until' => until_date, 'validations' => validations }] if rule_type.present?
      [{
        'start_time' => {
          'time' => start_time,
          'zone' => 'Europe/Vienna'
        },
        'rtimes' => [],
        'duration' => 1.hour.to_i,
        'rrules' => rrule_values
      }]
    end

    test 'test query for event_schedule with single occurrence' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(Time.zone.now) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Date.current, 'until' => Date.current })

      assert_equal(1, items.count)
    end

    test 'test query for event_schedule with single occurrence before search date' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(Time.zone.now.end_of_day - 1.day - 1.hour) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Date.current, 'until' => Date.current })

      assert_equal(0, items.count)
    end

    test 'test query for event_schedule with single occurrence after search date' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(Time.zone.now.beginning_of_day + 1.day) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Date.current, 'until' => Date.current })

      assert_equal(0, items.count)
    end

    test 'test query for event_schedule with single occurrence and daily rrule' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(Time.zone.now, 'Daily', Time.zone.now.end_of_day) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Date.current, 'until' => Date.current })

      assert_equal(1, items.count)
    end

    test 'test query for event_schedule with multiple occurrences and daily rrule' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(10.days.ago, 'Daily', Time.zone.now.end_of_day) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Date.current, 'until' => Date.current })

      assert_equal(1, items.count)
    end

    test 'test query for event_schedule with single occurrence and daily rrule before search date' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(Time.zone.now.end_of_day - 1.day - 1.hour, 'Daily', Time.zone.now.end_of_day - 1.day) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Date.current, 'until' => Date.current })

      assert_equal(0, items.count)
    end

    test 'test query for event_schedule with multiple occurrences and daily rrule before search date' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(Time.zone.now.end_of_day - 10.days - 1.hour, 'Daily', Time.zone.now.end_of_day - 1.day) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Date.current, 'until' => Date.current })

      assert_equal(0, items.count)
    end

    test 'test query for event_schedule with single occurrence and daily rrule after search date' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(Time.zone.now.beginning_of_day + 1.day, 'Daily', Time.zone.now.end_of_day + 1.day) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Date.current, 'until' => Date.current })

      assert_equal(0, items.count)
    end

    test 'test query for event_schedule with multiple occurrences and daily rrule after search date' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(Time.zone.now.beginning_of_day + 1.day, 'Daily', Time.zone.now.end_of_day + 10.days) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Date.current, 'until' => Date.current })

      assert_equal(0, items.count)
    end

    test 'test query for event_schedule with single occurrence and weekly rrule' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(Time.zone.now, 'Weekly', Time.zone.now.end_of_day, { 'day' => [Date.current.wday] }) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Date.current, 'until' => Date.current })

      assert_equal(1, items.count)
    end

    test 'test query for event_schedule with multiple occurrences and weekly rrule' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(3.weeks.ago, 'Weekly', Time.zone.now.end_of_day, { 'day' => [Date.current.wday] }) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Date.current, 'until' => Date.current })

      assert_equal(1, items.count)
    end

    test 'test query for event_schedule with single occurrence and weekly rrule before search date' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(Time.zone.now.end_of_day - 1.day - 1.hour, 'Weekly', Time.zone.now.end_of_day - 1.day, { 'day' => [(Date.current - 1.day).wday] }) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Date.current, 'until' => Date.current })

      assert_equal(0, items.count)
    end

    test 'test query for event_schedule with multiple occurrences and weekly rrule before search date' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(Time.zone.now.end_of_day - 2.weeks - 1.day - 1.hour, 'Weekly', Time.zone.now.end_of_day - 1.day, { 'day' => [(Date.current - 1.day).wday] }) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Date.current, 'until' => Date.current })

      assert_equal(0, items.count)
    end

    test 'test query for event_schedule with single occurrence and weekly rrule after search date' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(Time.zone.now.beginning_of_day + 1.day, 'Weekly', Time.zone.now.end_of_day + 1.day, { 'day' => [(Date.current + 1.day).wday] }) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Date.current, 'until' => Date.current })

      assert_equal(0, items.count)
    end

    test 'test query for event_schedule with multiple occurrences and weekly rrule after search date' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(Time.zone.now.beginning_of_day + 1.day, 'Weekly', Time.zone.now.end_of_day + 2.weeks, { 'day' => [(Date.current + 1.day).wday] }) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Date.current, 'until' => Date.current })

      assert_equal(0, items.count)
    end

    test 'test query for event_schedule with single occurrence and yearly rrule' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(Time.zone.now, 'Yearly', Time.zone.now.end_of_day) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Date.current, 'until' => Date.current })

      assert_equal(1, items.count)
    end

    test 'test query for event_schedule with multiple occurrences and yearly rrule' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(4.years.ago, 'Yearly', Time.zone.now.end_of_day) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Date.current, 'until' => Date.current })

      assert_equal(1, items.count)
    end

    test 'test query for event_schedule with single occurrence and yearly rrule before search date' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(Time.zone.now.end_of_day - 1.day - 1.hour, 'Yearly', Time.zone.now.end_of_day - 1.day) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Date.current, 'until' => Date.current })

      assert_equal(0, items.count)
    end

    test 'test query for event_schedule with multiple occurrences and yearly rrule before search date' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(Time.zone.now.end_of_day - 2.years - 1.day - 1.hour, 'Yearly', Time.zone.now.end_of_day - 1.day) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Date.current, 'until' => Date.current })

      assert_equal(0, items.count)
    end

    test 'test query for event_schedule with single occurrence and yearly rrule after search date' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(Time.zone.now.beginning_of_day + 1.day, 'Yearly', Time.zone.now.end_of_day + 1.day) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Date.current, 'until' => Date.current })

      assert_equal(0, items.count)
    end

    test 'test query for event_schedule with multiple occurrences and yearly rrule after search date' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(Time.zone.now.beginning_of_day + 1.day, 'Yearly', Time.zone.now.end_of_day + 2.years) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Date.current, 'until' => Date.current })

      assert_equal(0, items.count)
    end

    test 'test query for event_schedule should interpret date without time as start of day or end of day' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(Time.zone.now.beginning_of_day + 1.hour) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'until' => Date.current.iso8601 })

      assert_equal(1, items.count)

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'until' => Time.zone.now.beginning_of_day.iso8601 })

      assert_equal(0, items.count)

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Date.current.iso8601 })

      assert_equal(1, items.count)

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => Time.zone.now.end_of_day.iso8601 })

      assert_equal(0, items.count)
    end

    test 'test query for event_schedule should not find events at the end of their schedule' do
      create_content('Event', { name: 'DDD0', event_schedule: schedule_hash(Time.zone.now.beginning_of_day + 1.hour) })

      items = DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => (Time.zone.now.beginning_of_day + 2.hours).iso8601, 'until' => (Time.zone.now.beginning_of_day + 2.hours).iso8601 })

      assert_equal(0, items.count)
    end

    def create_overlay_event(data_hash)
      create_content('EventNewOverlay', { name: 'DDD0' }.merge(data_hash))
    end

    def schedule_search_count(date, relation = [])
      DataCycleCore::Filter::Search.new(locale: :de).schedule_search({ 'from' => date, 'until' => date }, relation).count
    end

    test 'override replaces the original schedule' do
      create_overlay_event(event_schedule: schedule_hash(Time.zone.now), event_schedule_override: schedule_hash(1.day.from_now))

      assert_equal(0, schedule_search_count(Date.current))
      assert_equal(1, schedule_search_count(Date.current + 1.day))
    end

    test 'add extends the original schedule' do
      create_overlay_event(event_schedule: schedule_hash(Time.zone.now), event_schedule_add: schedule_hash(1.day.from_now))

      assert_equal(1, schedule_search_count(Date.current))
      assert_equal(1, schedule_search_count(Date.current + 1.day))
    end

    test 'override replaces the original and the add schedule' do
      create_overlay_event(event_schedule: schedule_hash(Time.zone.now), event_schedule_add: schedule_hash(2.days.from_now), event_schedule_override: schedule_hash(1.day.from_now))

      assert_equal(0, schedule_search_count(Date.current))
      assert_equal(1, schedule_search_count(Date.current + 1.day))
      assert_equal(0, schedule_search_count(Date.current + 2.days))
    end

    test 'explicit relation resolves overlays too' do
      create_overlay_event(event_schedule: schedule_hash(Time.zone.now), event_schedule_override: schedule_hash(1.day.from_now))

      assert_equal(0, schedule_search_count(Date.current, 'event_schedule'))
      assert_equal(1, schedule_search_count(Date.current + 1.day, 'event_schedule'))
    end

    test 'removing the override restores the original schedule' do
      event = create_overlay_event(event_schedule: schedule_hash(Time.zone.now), event_schedule_override: schedule_hash(1.day.from_now))
      event.schedules.where(relation: 'event_schedule_override').delete_all

      assert_equal(1, schedule_search_count(Date.current))
      assert_equal(0, schedule_search_count(Date.current + 1.day))
    end

    test 'a host prepend on Common::Date still precedes Common::Schedule#in_schedule' do
      ancestors = DataCycleCore::Filter::Search.ancestors

      assert_operator(ancestors.index(DataCycleCore::Filter::Common::Date), :<, ancestors.index(DataCycleCore::Filter::Common::Schedule))
    end
  end
end
