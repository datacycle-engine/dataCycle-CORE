# frozen_string_literal: true

# [#28634] Rewrites the yearly schedules stored as the day of the year of their start, see
# db:configure:repair_yearly_schedules.
#
# The task runs an hour later: a jobs container the deploy has not replaced yet does not know it.
class RepairYearlySchedulesAcrossLeapYears < ActiveRecord::Migration[8.1]
  def up
    DataCycleCore::RunTaskJob.set(wait: 1.hour).perform_later('db:configure:repair_yearly_schedules')
  end

  def down
  end
end
