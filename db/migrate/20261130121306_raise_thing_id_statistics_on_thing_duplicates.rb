# frozen_string_literal: true

# The duplicate filter excludes contents by one NOT EXISTS on thing_duplicates.thing_id and one on
# thing_duplicate_id, and Postgres estimates what they remove from the distinct values of both columns.
# At the default target, ANALYZE puts each at about 5,200 on Bayern, where there are about 12,200, so
# the planner expects 98.5 % of the contents to pass instead of 94.6 %. At 1000 both counts are exact
# and the estimate is 96.6 %. RLP: 7,000 instead of 32,700, and 22,800 at 1000. A fixed n_distinct
# would carry one instance's ratio of pairs per content to every other instance.
# A rebuild of the table drops the target; test/db/migrate/statistics_targets_test.rb pins it.
class RaiseThingIdStatisticsOnThingDuplicates < ActiveRecord::Migration[8.1]
  def up
    execute 'ALTER TABLE thing_duplicates ALTER COLUMN thing_id SET STATISTICS 1000, ALTER COLUMN thing_duplicate_id SET STATISTICS 1000'
    execute 'ANALYZE thing_duplicates (thing_id, thing_duplicate_id)'
  end

  def down
    execute 'ALTER TABLE thing_duplicates ALTER COLUMN thing_id SET STATISTICS -1, ALTER COLUMN thing_duplicate_id SET STATISTICS -1'
    execute 'ANALYZE thing_duplicates (thing_id, thing_duplicate_id)'
  end
end
