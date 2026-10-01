# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class StatisticsRendererScheduleTest < DataCycleCore::TestCases::ActiveSupportTestCase
    # Fixed dates a year ahead keep every fixture inside the materialized occurrences window
    # (DataCycleCore.schedule_occurrences_range) without depending on the day the suite runs.
    setup do
      year = Date.current.year + 1
      @march = Date.new(year, 3, 1)
      @dst_sunday = Date.new(year, 10, 31)
      @dst_sunday -= 1 until @dst_sunday.sunday?
    end

    def at(date, hour)
      date.in_time_zone.change(hour:)
    end

    def schedule(start_time, duration: 1.hour, rule_type: nil, until_date: nil, validations: nil)
      rrules = [{ 'rule_type' => "IceCube::#{rule_type}Rule", 'interval' => '1', 'until' => until_date, 'validations' => validations }] if rule_type.present?

      { 'start_time' => { 'time' => start_time, 'zone' => 'Europe/Vienna' }, 'rtimes' => [], 'duration' => duration.to_i, 'rrules' => rrules }
    end

    def create_event(*schedules)
      create_content('Event', { name: 'Event', event_schedule: schedules })
    end

    def renderer(attribute: 'eventSchedule', group_by: 'day', time: nil, template_name: 'Event')
      DataCycleCore::ApiRenderer::StatisticsRenderer.new(
        query: DataCycleCore::Thing.where(template_name:),
        attribute:,
        group_by: group_by&.dup,
        data_format: 'object',
        time:
      )
    end

    def day_counts(from:, to:, **)
      time = { in: { min: from.iso8601, max: to.iso8601 } }
      JSON.parse(renderer(time:, **).render(:json))['data'].to_h { |d| [d['x'], d['y']] }
    end

    def march_counts(**)
      day_counts(from: @march, to: @march.end_of_month, **)
    end

    test 'single-day event with one slot counts once on that day' do
      create_event(schedule(at(@march, 10)))

      assert_equal({ @march.iso8601 => 1 }, march_counts)
    end

    test 'two slots on the same day count the event once' do
      create_event(schedule(at(@march, 10)), schedule(at(@march, 18)))

      assert_equal({ @march.iso8601 => 1 }, march_counts)
    end

    test 'multi-day event counts on every spanned day but not on its exclusive end' do
      create_event(schedule(at(@march + 10, 0), duration: 3.days))

      assert_equal({ (@march + 10).iso8601 => 1, (@march + 11).iso8601 => 1, (@march + 12).iso8601 => 1 }, march_counts)
    end

    test 'weekly series counts on every occurrence day' do
      start = at(@march, 19)
      create_event(schedule(start, rule_type: 'Weekly', until_date: start + 3.weeks, validations: { 'day' => [start.wday] }))

      assert_equal((0..3).to_h { |week| [(@march + (week * 7)).iso8601, 1] }, march_counts)
    end

    test 'occurrence reaching over the requested range counts only inside it' do
      create_event(schedule(at(@march - 2, 0), duration: 5.days))

      assert_equal({ @march.iso8601 => 1, (@march + 1).iso8601 => 1, (@march + 2).iso8601 => 1 }, march_counts)
    end

    test 'event across the autumn DST change yields each calendar day exactly once' do
      saturday = @dst_sunday - 1
      create_event(schedule(at(saturday, 20), duration: 62.hours))

      assert_equal((0..3).to_h { |offset| [(saturday + offset).iso8601, 1] }, day_counts(from: saturday - 7, to: saturday + 7))
    end

    test 'auxiliary schedule relations of the same thing are not counted' do
      event = create_event(schedule(at(@march, 10)))
      auxiliary = DataCycleCore::Schedule.new(thing_id: event.id, relation: 'validity_schedule')
      auxiliary.schedule_object = IceCube::Schedule.new(at(@march, 0), duration: 10.days.to_i)
      auxiliary.save!

      assert_equal({ @march.iso8601 => 1 }, march_counts)
    end

    test 'opening_time properties count like schedule properties' do
      opening_hours = schedule(at(@march, 11), duration: 3.hours).merge('end_time' => { 'time' => at(@march, 14), 'zone' => 'Europe/Vienna' })
      create_content('Gastronomischer Betrieb', { name: 'Restaurant', opening_hours_specification: [opening_hours] })

      assert_equal({ @march.iso8601 => 1 }, march_counts(attribute: 'openingHoursSpecification', template_name: 'Gastronomischer Betrieb'))
    end

    test 'range without occurrences returns an empty data array' do
      assert_equal({}, march_counts)
    end

    test 'schedule attribute without time range raises' do
      error = assert_raises(DataCycleCore::ApiRenderer::Error::RendererError) { renderer.render(:json) }

      assert_match(/time\[in\]\[min\]/, error.message)
    end

    test 'schedule attribute with a range over two years raises' do
      time = { in: { min: @march.iso8601, max: (@march + 2.years + 1).iso8601 } }
      error = assert_raises(DataCycleCore::ApiRenderer::Error::RendererError) { renderer(time:).render(:json) }

      assert_match(/2 years/, error.message)
    end

    test 'schedule attribute outside the materialized occurrences window raises' do
      from = DataCycleCore::Schedule.occurrences_range[:range_start] - 1.month
      time = { in: { min: from.iso8601, max: from.end_of_month.iso8601 } }
      error = assert_raises(DataCycleCore::ApiRenderer::Error::RendererError) { renderer(time:).render(:json) }

      assert_match(/materialized/, error.message)
    end

    test 'internal method names are no groupBy values' do
      error = assert_raises(DataCycleCore::ApiRenderer::Error::RendererError) { renderer(group_by: 'schedule_error').render(:json) }

      assert_match(/wrong groupBy/, error.message)
    end

    test 'schedule attribute without groupBy raises' do
      time = { in: { min: @march.iso8601, max: @march.end_of_month.iso8601 } }
      error = assert_raises(DataCycleCore::ApiRenderer::Error::RendererError) { renderer(group_by: nil, time:).render(:json) }

      assert_match(/groupBy/, error.message)
    end
  end
end
