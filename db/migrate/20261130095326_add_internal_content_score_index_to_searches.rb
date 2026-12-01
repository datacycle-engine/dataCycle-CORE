# frozen_string_literal: true

# Redmine #53749: an index and statistics for the expression Filter::Common::AdvancedNumeric
# compares for internal_content_score (see INDEXED_ATTRIBUTES there). Partial, so it holds only the
# rows with a score; Postgres ignores the statistics of a partial index, so the estimate comes from
# the statistics object instead.
#
# Built concurrently while the old code serves. Waiting for older transactions counts as a lock wait,
# and an import can hold one longer than the minute MigrationTimeoutsExtension allows. A build that
# failed anyway leaves an invalid index, which IF NOT EXISTS would keep, so a rerun drops it first.
class AddInternalContentScoreIndexToSearches < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  INDEX = 'index_searches_on_internal_content_score'
  STATISTICS = 'searches_internal_content_score_stat'
  VALUE = "(CASE WHEN jsonb_typeof(advanced_attributes -> 'internal_content_score' -> 0) = 'number' THEN (advanced_attributes -> 'internal_content_score' -> 0)::numeric END)"

  def up
    execute "SET lock_timeout = '15min'"
    execute "DROP INDEX CONCURRENTLY IF EXISTS #{INDEX}" if invalid_index?
    execute "CREATE STATISTICS IF NOT EXISTS #{STATISTICS} ON (#{VALUE}) FROM searches"
    execute "CREATE INDEX CONCURRENTLY IF NOT EXISTS #{INDEX} ON searches (#{VALUE}, locale) WHERE #{VALUE} IS NOT NULL"
    execute 'ANALYZE searches'
  end

  def down
    execute "DROP INDEX CONCURRENTLY IF EXISTS #{INDEX}"
    execute "DROP STATISTICS IF EXISTS #{STATISTICS}"
  end

  private

  def invalid_index?
    select_value("SELECT NOT indisvalid FROM pg_index WHERE indexrelid = to_regclass('#{INDEX}')") == true
  end
end
