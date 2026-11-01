# frozen_string_literal: true

# Redmine #50673: opening a stored filter used to touch updated_at, so it recorded access rather than
# edits. seen_at takes over "last opened"; the search history sorts and pages per user on it.
#
# The default comes first, so stored filters saved while the backfill runs get NOW() instead of NULL,
# which recently_seen would sort first. Existing rows stay NULL until the backfill copies updated_at,
# their best "last opened" value so far. Watch lists stay NULL, nothing reads seen_at for them.
class AddSeenAtToCollections < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def up
    # a bulk change_table would look the new column up for change_default before adding it
    # rubocop:disable-next Rails/BulkChangeTable
    add_column :collections, :seen_at, :datetime, if_not_exists: true
    change_column_default :collections, :seen_at, from: nil, to: -> { 'NOW()' }

    loop do
      updated = execute(<<~SQL.squish).cmd_tuples
        UPDATE collections
        SET seen_at = updated_at
        WHERE id IN (
            SELECT id
            FROM collections
            WHERE type = 'DataCycleCore::StoredFilter'
              AND seen_at IS NULL
            LIMIT 10000
          )
      SQL
      break if updated.zero?
    end

    add_index :collections, [:user_id, :seen_at], algorithm: :concurrently, if_not_exists: true
  end

  def down
    remove_index :collections, [:user_id, :seen_at], algorithm: :concurrently, if_exists: true
    remove_column :collections, :seen_at, if_exists: true
  end
end
