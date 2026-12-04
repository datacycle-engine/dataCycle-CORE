# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Deleting a referenced row looks up every foreign key to it, and without an index that leads with
  # the key's columns that reads the whole table (AddForeignKeyIndexes). A partial index does not
  # count: the lookup filters by the key alone, so it cannot use one whose condition names another
  # column. The test database replays every migration, so a foreign key added without an index
  # fails here.
  class ForeignKeyIndexesTest < DataCycleCore::TestCases::ActiveSupportTestCase
    LEFT_WITHOUT_INDEX = {
      'thing_histories.external_source_id' => 'looked up only when an external system is deleted, and several GB large on big instances',
      'thing_histories.template_name' => 'looked up only when a template is deleted, and several GB large on big instances',
      'concepts.concept_scheme_id' => 'open until the query statistics of Redmine #53770 show whether lookups by tree outweigh its cost on every rewrite of a concept',
      'concept_links.child_id' => 'indexed for broader links only, so deleting a concept reads index_concept_links_on_parent_id_and_child_id instead: 0.8 ms warm per concept on RPT'
    }.freeze

    test 'every foreign key has an index that leads with its columns' do
      assert_equal LEFT_WITHOUT_INDEX.keys.sort, unindexed_foreign_keys.sort
    end

    private

    def unindexed_foreign_keys
      ActiveRecord::Base.connection.select_values(<<~SQL.squish)
        SELECT format('%s.%s', c.conrelid::regclass, string_agg(a.attname, ',' ORDER BY k.position))
        FROM pg_constraint c
        CROSS JOIN LATERAL unnest(c.conkey) WITH ORDINALITY k(attnum, position)
        JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = k.attnum
        WHERE c.contype = 'f'
          AND NOT EXISTS (
            SELECT 1 FROM pg_index i
            WHERE i.indrelid = c.conrelid
              AND i.indpred IS NULL
              AND (i.indkey::int2[])[0:array_length(c.conkey, 1) - 1] @> c.conkey
              AND (i.indkey::int2[])[0:array_length(c.conkey, 1) - 1] <@ c.conkey
          )
        GROUP BY c.oid, c.conrelid
      SQL
    end
  end
end
