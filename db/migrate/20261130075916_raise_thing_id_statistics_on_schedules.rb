# frozen_string_literal: true

# At the default target, ANALYZE puts schedules.thing_id at 75,000 distinct values on RLP, where there
# are 259,000 (about two schedules per content), so the planner reckons with seven schedules for each
# content. An in_schedule filter next to a concept filter then reads every schedule in the time
# window first (0.72 s for RLP's "Pfalz Veranstaltungen") instead of looking up the schedules of the
# concept's contents (0.35 s). At 1000 the estimate is 205,000. A fixed n_distinct would carry RLP's
# ratio of schedules per content to every other instance.
# A rebuild of the table drops the target; test/db/migrate/statistics_targets_test.rb pins it.
class RaiseThingIdStatisticsOnSchedules < ActiveRecord::Migration[8.1]
  def up
    execute 'ALTER TABLE schedules ALTER COLUMN thing_id SET STATISTICS 1000'
    execute 'ANALYZE schedules (thing_id)'
  end

  def down
    execute 'ALTER TABLE schedules ALTER COLUMN thing_id SET STATISTICS -1'
    execute 'ANALYZE schedules (thing_id)'
  end
end
