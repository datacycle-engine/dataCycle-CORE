# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ScheduleEditorTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    before(:all) do
      schedule = DataCycleCore::TestPreparations.generate_schedule(1.day.from_now.midday, nil, 1.hour, frequency: nil)
      @event = create_content('Event', {
        name: 'ScheduleEditorEvent',
        event_schedule: [schedule.serialize_schedule_object.schedule_object.to_hash]
      })
    end

    setup do
      sign_in(User.find_by(email: 'tester@datacycle.at'))
    end

    test 'excluded dates are not offered for a single occurrence, additional dates stay outside the rule blocks' do
      get edit_thing_path(@event)

      assert_response :success
      assert_select '.rrules.single_occurrence .special-dates.daily'
      assert_select '.rrules .special-dates.single_occurrence', count: 0
      assert_select '.rrules > input[type="hidden"][name$="[rtimes]"]'
    end

    # mein.toubiz stores a cancelled date as an exclusion, on a single occurrence as well, and sets no
    # event_status: hidden and disabled, the exclusion would be dropped by any save of the event.
    test 'a single occurrence keeps the excluded dates it already holds' do
      start = 1.day.from_now.midday
      schedule = DataCycleCore::TestPreparations.generate_schedule(start, nil, 1.hour, frequency: nil)
      schedule.schedule_object.add_exception_time(start)
      event = create_content('Event', {
        name: 'ScheduleEditorCancelledEvent',
        event_schedule: [schedule.serialize_schedule_object.schedule_object.to_hash]
      })

      get edit_thing_path(event)

      assert_response :success
      assert_select '.rrules.single_occurrence .special-dates.single_occurrence input[name$="[extimes]"]'
    end
  end
end
