# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Every column whose statistics target a migration raised; that migration says why. The test database
  # replays every migration, so a test fails once a later one rebuilds the table without setting the
  # target again: a copy made with `CREATE TABLE ... (LIKE x INCLUDING ALL)` gets the default target.
  class StatisticsTargetsTest < DataCycleCore::TestCases::ActiveSupportTestCase
    {
      'collected_concept_contents' => ['concept_id'],
      'schedules' => ['thing_id'],
      'thing_duplicates' => ['thing_id', 'thing_duplicate_id']
    }.each do |table, columns|
      columns.each do |column|
        test "#{table}.#{column} keeps a statistics target of 1000" do
          target = ActiveRecord::Base.connection.select_value(ActiveRecord::Base.sanitize_sql_array([<<~SQL.squish, table, column]))
            SELECT attstattarget FROM pg_attribute WHERE attrelid = ?::regclass AND attname = ?
          SQL

          assert_equal 1000, target
        end
      end
    end
  end
end
