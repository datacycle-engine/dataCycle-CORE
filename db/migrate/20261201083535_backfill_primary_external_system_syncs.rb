# frozen_string_literal: true

# #33550 - Step 4 (migrate): give every Thing that has a column-based external origin
# (things.external_source_id / external_key) a matching primary external_system_syncs row
# (is_primary = true, sync_type = 'import'). Idempotent and set-based so it can run on large
# tenants and be re-run safely.
#
# This is a SCHEMA migration (db/migrate), not a data migration (db/data_migrate), on purpose:
# `db:migrate` must run it BEFORE the column-drop migration that follows it. `dc:update` runs
# `db:migrate` and `db:migrate:data` as separate steps (all schema migrations first), so a data
# migration here would run AFTER the columns were already dropped. Keeping it in db/migrate makes
# the whole change deployable in a single `db:migrate` (flag -> backfill -> drop, in order).
#
# disable_ddl_transaction!: batched INSERTs auto-commit so a huge things table does not build one
# giant transaction / long lock.
class BackfillPrimaryExternalSystemSyncs < ActiveRecord::Migration[8.0]
  disable_ddl_transaction!

  BATCH_SIZE = 5000

  def up
    # A database that ran this migration under its first version, 20260716120100, has dropped the columns.
    return say('things.external_source_id is gone, the primary syncs are in place') unless column_exists?(:things, :external_source_id)

    create_window_triggers

    # A source-less external_key cannot become a (source-bound) primary sync - the sync requires
    # external_system_id. AddLocalKeyToThings has copied these into things.local_key, and the trigger
    # copies those the old code writes from now on; this takes in those it wrote in between.
    execute <<~SQL.squish
      UPDATE things SET local_key = external_key
      WHERE external_source_id IS NULL AND external_key IS NOT NULL AND local_key IS DISTINCT FROM external_key
    SQL
    orphan_keys = select_value('SELECT COUNT(*) FROM things WHERE external_source_id IS NULL AND external_key IS NOT NULL').to_i
    say "#{orphan_keys} thing(s) carry an external_key without an external_source_id - these get NO primary sync, their key stays in local_key." if orphan_keys.positive?

    # 1) Promote an already-existing matching sync to primary where one is present (e.g. a
    #    self-referential import row), one per Thing, so we never duplicate it in step 2.
    promoted = execute(<<~SQL.squish).cmd_tuples
      UPDATE external_system_syncs
        SET is_primary = true, sync_type = 'import', updated_at = now()
        WHERE id IN (
          SELECT DISTINCT ON (t.id) es.id
          FROM things t
          JOIN external_system_syncs es
            ON es.syncable_id = t.id
           AND es.syncable_type = 'DataCycleCore::Thing'
           AND es.external_system_id = t.external_source_id
           AND es.external_key IS NOT DISTINCT FROM t.external_key
          WHERE t.external_source_id IS NOT NULL
            AND NOT EXISTS (
              SELECT 1 FROM external_system_syncs p
              WHERE p.syncable_id = t.id AND p.syncable_type = 'DataCycleCore::Thing' AND p.is_primary
            )
          ORDER BY t.id, (es.sync_type = 'import') DESC, es.created_at ASC
        )
    SQL
    say "promoted #{promoted} existing sync(s) to primary"

    # 2) Insert a primary sync for every remaining Thing that has a column origin but no primary
    #    sync yet, in batches that walk things.id, each starting where the last one ended: a batch
    #    that skips the Things done before it is slower than the one before.
    total = 0
    last_id = '00000000-0000-0000-0000-000000000000'
    loop do
      batch_end = select_value(<<~SQL.squish)
        SELECT b.id FROM (
          SELECT t.id FROM things t
          WHERE t.external_source_id IS NOT NULL AND t.id > '#{last_id}'
          ORDER BY t.id
          LIMIT #{BATCH_SIZE}
        ) b
        ORDER BY b.id DESC
        LIMIT 1
      SQL
      break if batch_end.nil?

      total += insert_primary_syncs("t.id > '#{last_id}' AND t.id <= '#{batch_end}'")
      last_id = batch_end
    end
    say "created #{total} primary sync(s)"
  end

  def down
    raise ActiveRecord::IrreversibleMigration, 'Backfilled primary syncs cannot be distinguished from organically created ones.'
  end

  # The old code serves until DropExternalSourceColumnsFromThings takes its lock and drops these triggers
  # again. Until then mirror_things_origin_trigger copies each of its writes to the columns into the
  # primary sync, among them a Thing created behind the batches' cursor or after them and a key changed
  # after its batch, and release_claimed_primary_trigger gives a primary sync it takes for one of its own
  # syncs back to it.
  def create_window_triggers
    execute mirror_things_origin_function
    execute <<~SQL.squish
      CREATE OR REPLACE TRIGGER mirror_things_origin_trigger
      AFTER INSERT OR UPDATE OF external_source_id, external_key ON public.things
      FOR EACH ROW EXECUTE FUNCTION public.mirror_things_origin_trigger_function();
    SQL
    execute release_claimed_primary_function
    execute <<~SQL.squish
      CREATE OR REPLACE TRIGGER release_claimed_primary_trigger
      AFTER UPDATE OF sync_type ON public.external_system_syncs
      FOR EACH ROW WHEN (OLD.is_primary AND NEW.is_primary AND NEW.sync_type IS DISTINCT FROM OLD.sync_type)
      EXECUTE FUNCTION public.release_claimed_primary_trigger_function();
    SQL
  end

  def drop_window_triggers
    execute 'DROP TRIGGER IF EXISTS release_claimed_primary_trigger ON public.external_system_syncs;'
    execute 'DROP FUNCTION IF EXISTS public.release_claimed_primary_trigger_function();'
    execute 'DROP TRIGGER IF EXISTS mirror_things_origin_trigger ON public.things;'
    execute 'DROP FUNCTION IF EXISTS public.mirror_things_origin_trigger_function();'
  end

  private

  # The old code's switch to an import sync (switch_primary_external_system) writes the columns before it
  # destroys that sync, whose system, key and sync_type 'import' would then collide with the primary in
  # index_external_system_syncs_on_unique_attributes: the function deletes that sync first, and the
  # destroy finds nothing left. A key written without a system goes to local_key, where
  # AddLocalKeyToThings put the earlier ones: the old demote clears the system of the embedded contents
  # and keeps their keys, which a promote moves back under the new system.
  # @return [String] the SQL that creates the function behind mirror_things_origin_trigger
  def mirror_things_origin_function
    <<~SQL.squish
      CREATE OR REPLACE FUNCTION public.mirror_things_origin_trigger_function() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        IF NEW.external_source_id IS NULL THEN
          DELETE FROM external_system_syncs
          WHERE syncable_id = NEW.id AND syncable_type = 'DataCycleCore::Thing' AND is_primary;
          UPDATE things SET local_key = NEW.external_key
          WHERE id = NEW.id AND NEW.external_key IS NOT NULL AND local_key IS DISTINCT FROM NEW.external_key;
        ELSE
          DELETE FROM external_system_syncs
          WHERE syncable_id = NEW.id AND syncable_type = 'DataCycleCore::Thing' AND NOT is_primary
            AND sync_type = 'import' AND external_system_id = NEW.external_source_id AND external_key = NEW.external_key;
          INSERT INTO external_system_syncs
            (id, syncable_id, syncable_type, external_system_id, external_key, sync_type, is_primary, status, created_at, updated_at)
          VALUES (gen_random_uuid(), NEW.id, 'DataCycleCore::Thing', NEW.external_source_id, NEW.external_key, 'import', true, 'success', now(), now())
          ON CONFLICT (syncable_id, syncable_type) WHERE is_primary
          DO UPDATE SET external_system_id = EXCLUDED.external_system_id, external_key = EXCLUDED.external_key, updated_at = now();
        END IF;
        RETURN NULL;
      END;
      $$;
    SQL
  end

  # The old code's external_system_sync_by_system falls back to any sync of the system it is given, the
  # primary sync among them, and sets the sync_type it asks for: a push to the system a content is
  # imported from turns the origin into the export sync, whose answer then overwrites its key, and
  # switch_primary_external_system turns it into the duplicate of the origin it replaces. The function
  # leaves that row to the old code and gives the content a new primary sync from the columns. Neither
  # the mirror's upsert nor the backfill's promote changes the sync_type of a primary sync.
  # @return [String] the SQL that creates the function behind release_claimed_primary_trigger
  def release_claimed_primary_function
    <<~SQL.squish
      CREATE OR REPLACE FUNCTION public.release_claimed_primary_trigger_function() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        UPDATE external_system_syncs SET is_primary = false WHERE id = NEW.id;
        INSERT INTO external_system_syncs
          (id, syncable_id, syncable_type, external_system_id, external_key, sync_type, is_primary, status, created_at, updated_at)
        SELECT gen_random_uuid(), t.id, 'DataCycleCore::Thing', t.external_source_id, t.external_key, 'import', true, 'success', now(), now()
        FROM things t
        WHERE t.id = NEW.syncable_id AND t.external_source_id IS NOT NULL;
        RETURN NULL;
      END;
      $$;
    SQL
  end

  # ON CONFLICT DO NOTHING guards the partial unique indexes. Given the old UNIQUE(external_source_id,
  # external_key) index and the promote in step 1, a candidate conflicts only with a primary sync that
  # mirror_things_origin_trigger wrote after this statement's snapshot, which is the newer one.
  # A demote leaves nothing to conflict with: its trigger finds no primary sync to delete before this
  # statement has inserted one, which would bring back the origin the demote removed. FOR SHARE makes the
  # demote wait for this statement's commit, or makes this statement re-read the cleared columns and
  # skip that Thing.
  # @param range [String] an SQL condition on things t
  # @return [Integer] the primary syncs inserted
  def insert_primary_syncs(range)
    execute(<<~SQL.squish).cmd_tuples
      INSERT INTO external_system_syncs
        (id, syncable_id, syncable_type, external_system_id, external_key, sync_type, is_primary, status, created_at, updated_at)
      SELECT gen_random_uuid(), t.id, 'DataCycleCore::Thing', t.external_source_id, t.external_key, 'import', true, 'success', now(), now()
      FROM things t
      WHERE t.external_source_id IS NOT NULL AND #{range}
        AND NOT EXISTS (
          SELECT 1 FROM external_system_syncs es
          WHERE es.syncable_id = t.id AND es.syncable_type = 'DataCycleCore::Thing' AND es.is_primary
        )
      FOR SHARE OF t
      ON CONFLICT DO NOTHING
    SQL
  end
end
