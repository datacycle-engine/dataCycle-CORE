# frozen_string_literal: true

# Redmine #53749: the index and statistics of AddInternalContentScoreIndexToSearches, built the same
# way for the same reasons, for the imported scores Filter::Common::AdvancedNumeric now compares
# alike. An instance without them gets empty indexes, at the cost of reading searches once per index.
class AddScoreIndexesToSearches < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  ATTRIBUTES = ['content_score', 'feratel_content_score'].freeze

  def up
    execute "SET lock_timeout = '15min'"

    ATTRIBUTES.each do |attribute|
      value = value_of(attribute)

      execute "DROP INDEX CONCURRENTLY IF EXISTS #{index_for(attribute)}" if invalid_index?(index_for(attribute))
      execute "CREATE STATISTICS IF NOT EXISTS #{statistics_for(attribute)} ON (#{value}) FROM searches"
      execute "CREATE INDEX CONCURRENTLY IF NOT EXISTS #{index_for(attribute)} ON searches (#{value}, locale) WHERE #{value} IS NOT NULL"
    end

    execute 'ANALYZE searches'
  end

  def down
    ATTRIBUTES.each do |attribute|
      execute "DROP INDEX CONCURRENTLY IF EXISTS #{index_for(attribute)}"
      execute "DROP STATISTICS IF EXISTS #{statistics_for(attribute)}"
    end
  end

  private

  def index_for(attribute)
    "index_searches_on_#{attribute}"
  end

  def statistics_for(attribute)
    "searches_#{attribute}_stat"
  end

  def value_of(attribute)
    "(CASE WHEN jsonb_typeof(advanced_attributes -> '#{attribute}' -> 0) = 'number' THEN (advanced_attributes -> '#{attribute}' -> 0)::numeric END)"
  end

  def invalid_index?(index)
    select_value("SELECT NOT indisvalid FROM pg_index WHERE indexrelid = to_regclass('#{index}')") == true
  end
end
