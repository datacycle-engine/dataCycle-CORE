# frozen_string_literal: true

# The Migrator loads migrations with `load`, which require_relative does not track: the guard keeps the
# file from being loaded a second time.
require_relative '20261201083535_backfill_primary_external_system_syncs' unless defined?(BackfillPrimaryExternalSystemSyncs)

# #33550 moves a Thing's external origin into external_system_syncs, where a key needs a system. A
# key without one is no origin but the content's own identifier - the AI agents' (AiAgentService),
# the per-locale embedded copies of datacycle-feature-generated-translation ("<embedded id>/<locale>")
# - and DropExternalSourceColumnsFromThings would take it along. It moves to a column of its own while
# things.external_key is still there to read, and down hands it back.
#
# thing_histories gets the column as well: to_thing_history copies every thing_histories column from
# things, and Content::Restorable restores every things column from a history.
#
# Outside a transaction, so the ACCESS EXCLUSIVE lock of ADD COLUMN ends with it: held over the
# index build and the UPDATE, it kept every request off things for 4.7 s on VTG while the old code
# still served. Each step can run again.
class AddLocalKeyToThings < ActiveRecord::Migration[8.0]
  disable_ddl_transaction!

  def up
    add_column :things, :local_key, :string, if_not_exists: true
    add_column :thing_histories, :local_key, :string, if_not_exists: true
    drop_invalid_index(:things, 'index_things_on_local_key')
    add_index :things, :local_key, where: 'local_key IS NOT NULL', if_not_exists: true, algorithm: :concurrently

    return say('things.external_key is already gone, nothing to move') unless column_exists?(:things, :external_key)

    execute <<~SQL.squish
      UPDATE things
      SET local_key = external_key
      WHERE external_source_id IS NULL
        AND external_key IS NOT NULL
        AND local_key IS NULL;
    SQL
  end

  def down
    # A rollback of DropExternalSourceColumnsFromThings brought back the backfill's triggers, which write local_key.
    BackfillPrimaryExternalSystemSyncs.new.drop_window_triggers
    if column_exists?(:things, :external_key)
      execute <<~SQL.squish
        UPDATE things
        SET external_key = local_key
        WHERE external_source_id IS NULL
          AND external_key IS NULL
          AND local_key IS NOT NULL;
      SQL
    end

    remove_index :things, :local_key, if_exists: true, algorithm: :concurrently
    remove_column :thing_histories, :local_key, if_exists: true
    remove_column :things, :local_key, if_exists: true
  end

  private

  # A concurrent build that fails, on the migrations' lock_timeout say, leaves its index invalid, and
  # if_not_exists would keep that index on the next run.
  def drop_invalid_index(table, name)
    return if indexes(table).none? { |index| index.name == name && !index.valid? }

    remove_index table, name:, algorithm: :concurrently
  end
end
