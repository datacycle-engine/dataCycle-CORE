# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class DbTasksTest < DataCycleCore::TestCases::ActiveSupportTestCase
    test 'repair_yearly_schedules moves a series from the day of the year of its start to its month and day, and leaves any other day of the year' do
      leap_year = ((Date.current.year + 1)..).find { |year| Date.leap?(year) }
      # 00:00 in Vienna is 23:00 UTC the day before, so a check on the UTC date would skip this series
      dtstart = Time.zone.local(leap_year - 1, 12, 24)
      event = create_content('Event', { name: 'Yearly On Christmas Eve' })
      linking = create_content('POI', { name: 'Linking Yearly On Christmas Eve', linked_thing: [event.id] })
      derived = DataCycleCore::Schedule.create!(
        thing_id: event.id, relation: 'event_schedule', dtstart:, duration: 2.hours,
        rrule: IceCube::Rule.yearly.day_of_year(dtstart.yday).hour_of_day(0).until(Time.zone.local(leap_year, 12, 31)).to_ical
      )
      chosen_rrule = IceCube::Rule.yearly.day_of_year(100).hour_of_day(0).to_ical
      chosen = DataCycleCore::Schedule.create!(dtstart:, rrule: chosen_rrule)
      DataCycleCore::Thing.where(id: [event.id, linking.id]).update_all(cache_valid_since: 1.day.ago)

      assert_equal(Time.zone.local(leap_year, 12, 23, 2), derived.dtend, 'before the repair the series ends a day early')

      capture_io { DataCycleCore::RakeTaskService.invoke('db:configure:repair_yearly_schedules') }

      expected = [dtstart, Time.zone.local(leap_year, 12, 24)]
      # reload would keep the schedule object the record memoized before the repair
      derived = DataCycleCore::Schedule.find(derived.id)

      assert_equal(expected, derived.schedule_object.all_occurrences.map(&:start_time))
      assert_equal(expected, Array(derived.occurrences_array).map { |o| o.begin.in_time_zone })
      assert_equal(expected.last + 2.hours, derived.dtend)
      assert_equal(chosen_rrule, DataCycleCore::Schedule.find(chosen.id).rrule)
      assert_operator(event.reload.cache_valid_since, :>, 1.minute.ago)
      assert_operator(linking.reload.cache_valid_since, :>, 1.minute.ago)
      assert_output(/Rewrote 0 /) { DataCycleCore::RakeTaskService.invoke('db:configure:repair_yearly_schedules') }
    end

    test 'repair_yearly_schedules leaves a series without a start' do
      # create! stores the current time for a missing start
      DataCycleCore::Schedule.create!(rrule: IceCube::Rule.yearly.day_of_year(358).to_ical).update_column(:dtstart, nil)

      assert_output(/Rewrote 0 /) { DataCycleCore::RakeTaskService.invoke('db:configure:repair_yearly_schedules') }
    end
  end
end
