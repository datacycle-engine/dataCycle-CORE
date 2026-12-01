# frozen_string_literal: true

# ANALYZE samples 300 rows per unit of statistics target, too few for concept_id's skew: on RLP's
# 39 million rows, the default 30,000 put concept_id at 1,799 distinct values (there are 18,242), so
# the planner guessed ~3,700 rows for each concept outside the 100 most common. The dashboard query
# for three concepts holding one content each, in its default order with LIMIT 26, then walked the
# whole things index on that order for 26 hits that never came: 5-17 s. At 1000 the guess drops to
# ~300 rows and the query sorts the three hits instead (0.5 ms). A fixed n_distinct would go stale.
# A rebuild of the table drops the target; test/db/migrate/statistics_targets_test.rb pins it.
class RaiseConceptIdStatisticsOnCollectedConceptContents < ActiveRecord::Migration[8.1]
  def up
    execute 'ALTER TABLE collected_concept_contents ALTER COLUMN concept_id SET STATISTICS 1000'
    execute 'ANALYZE collected_concept_contents (concept_id)'
  end

  def down
    execute 'ALTER TABLE collected_concept_contents ALTER COLUMN concept_id SET STATISTICS -1'
    execute 'ANALYZE collected_concept_contents (concept_id)'
  end
end
