# frozen_string_literal: true

# The Migrator loads migrations with `load`, which require_relative does not track: the guard keeps the
# file from being loaded a second time.
require_relative '20261201083535_backfill_primary_external_system_syncs' unless defined?(BackfillPrimaryExternalSystemSyncs)

# #33550 - Step 1 (expand): make external_system_syncs able to hold the single
# "primary" external origin of a Thing (formerly things.external_source_id / external_key).
#
# Additive only: the new flag defaults to false, so no existing row participates in the
# partial unique indexes yet. BackfillPrimaryExternalSystemSyncs and the drop of the things
# columns follow in the same db:migrate.
class AddPrimaryFlagToExternalSystemSyncs < ActiveRecord::Migration[8.0]
  disable_ddl_transaction!

  def up
    add_column :external_system_syncs, :is_primary, :boolean, null: false, default: false, if_not_exists: true

    # At most one primary sync per syncable (replaces the implicit "one origin per thing").
    drop_invalid_index(:external_system_syncs, 'index_ess_on_syncable_primary')
    add_index :external_system_syncs, [:syncable_id, :syncable_type],
              unique: true,
              where: 'is_primary',
              name: 'index_ess_on_syncable_primary',
              if_not_exists: true,
              algorithm: :concurrently

    # Direct replacement for index_things_on_external_source_id_and_external_key:
    # a given (external_system, external_key) is the primary origin of at most one Thing.
    drop_invalid_index(:external_system_syncs, 'index_ess_on_primary_external_system_key')
    add_index :external_system_syncs, [:external_system_id, :external_key],
              unique: true,
              where: "is_primary AND syncable_type = 'DataCycleCore::Thing'",
              name: 'index_ess_on_primary_external_system_key',
              if_not_exists: true,
              algorithm: :concurrently

    # Replacement for index_things_on_external_key: a key looked up without its system,
    # `Thing.find_by(external_key: k)`, which the trigram index answers in milliseconds, not microseconds.
    drop_invalid_index(:external_system_syncs, 'index_ess_on_primary_external_key')
    add_index :external_system_syncs, :external_key,
              where: "is_primary AND syncable_type = 'DataCycleCore::Thing'",
              name: 'index_ess_on_primary_external_key',
              if_not_exists: true,
              algorithm: :concurrently
  end

  def down
    # A rollback of DropExternalSourceColumnsFromThings brought back the backfill's triggers, which read is_primary.
    BackfillPrimaryExternalSystemSyncs.new.drop_window_triggers
    remove_index :external_system_syncs, name: 'index_ess_on_primary_external_key', if_exists: true
    remove_index :external_system_syncs, name: 'index_ess_on_primary_external_system_key', if_exists: true
    remove_index :external_system_syncs, name: 'index_ess_on_syncable_primary', if_exists: true
    remove_column :external_system_syncs, :is_primary, if_exists: true
  end

  private

  # A concurrent build that fails, on the migrations' lock_timeout say, leaves its index invalid, and
  # if_not_exists would keep that index on the next run.
  def drop_invalid_index(table, name)
    return if indexes(table).none? { |index| index.name == name && !index.valid? }

    remove_index table, name:, algorithm: :concurrently
  end
end
