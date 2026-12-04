# frozen_string_literal: true

# The Migrator loads migrations with `load`, which require_relative does not track: the guard keeps the
# file from being loaded a second time.
require_relative '20261201083535_backfill_primary_external_system_syncs' unless defined?(BackfillPrimaryExternalSystemSyncs)

# #33550 - Step 6 (contract): drop things.external_source_id / external_key. The primary origin is
# now the is_primary external_system_syncs row (populated by the backfill migration that runs just
# before this one). thing_histories keeps its snapshot columns.
#
# Three database objects reference the things columns and are moved onto external_system_syncs /
# the primary sync here:
#   * delete_things_external_source_trigger (BEFORE UPDATE OF external_source_id, external_key on
#     things) - cleaned external_hashes when a Thing's origin changed -> moved to a trigger on
#     external_system_syncs.
#   * delete_external_hashes_trigger_1 (AFTER DELETE on thing_translations) - joined things to find
#     external_hashes -> joins the primary sync instead.
#   * to_thing_history - copies every thing_histories column from the matching things column ->
#     sources external_source_id/external_key from the primary sync (they no longer exist on things).
class DropExternalSourceColumnsFromThings < ActiveRecord::Migration[8.0]
  def up
    # BackfillPrimaryExternalSystemSyncs's triggers have kept the primary syncs in step with the old
    # code's writes up to here. This migration's lock keeps those writes out from here on.
    BackfillPrimaryExternalSystemSyncs.new.drop_window_triggers

    # 1. relocate the "origin changed -> drop cached raw import data" cleanup onto the sync table,
    #    then drop the things trigger + its function.
    execute 'DROP TRIGGER IF EXISTS delete_things_external_source_trigger ON public.things;'
    execute 'DROP FUNCTION IF EXISTS public.delete_things_external_source_trigger_function();'

    execute <<~SQL.squish
      CREATE OR REPLACE FUNCTION public.delete_external_hashes_for_primary_sync_trigger_function() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        IF OLD.is_primary AND OLD.syncable_type = 'DataCycleCore::Thing' THEN
          IF TG_OP = 'DELETE'
             OR NOT NEW.is_primary
             OR NEW.external_system_id IS DISTINCT FROM OLD.external_system_id
             OR NEW.external_key IS DISTINCT FROM OLD.external_key THEN
            DELETE FROM external_hashes eh
            WHERE eh.external_source_id = OLD.external_system_id AND eh.external_key = OLD.external_key;
          END IF;
        END IF;
        RETURN NULL;
      END;
      $$;
    SQL

    execute <<~SQL.squish
      CREATE OR REPLACE TRIGGER delete_external_hashes_for_primary_sync_trigger
      AFTER DELETE OR UPDATE OF external_system_id, external_key, is_primary ON public.external_system_syncs
      FOR EACH ROW EXECUTE FUNCTION public.delete_external_hashes_for_primary_sync_trigger_function();
    SQL

    # 2. the translation-delete external_hashes cleanup joins the primary sync instead of things.
    execute delete_external_hashes_trigger_1_via_primary_sync

    # 3. to_thing_history sources the two columns from the primary sync.
    execute to_thing_history_via_primary_sync

    # 4. external_hashes has a composite FK to things(external_source_id, external_key) whose ON
    #    DELETE CASCADE cleanup is now covered by delete_external_hashes_for_primary_sync_trigger
    #    (it fires on primary-sync DELETE). The FK also depends on the unique index below, so drop it.
    execute 'ALTER TABLE external_hashes DROP CONSTRAINT IF EXISTS fk_external_hashes_things;'

    # 5. drop the columns + their indexes from things (thing_histories keeps its own). Kept as
    #    separate statements (not a bulk change_table) as they interleave with the index/constraint
    #    drops above and use if_exists for idempotency.
    remove_index :things, name: 'index_things_on_external_source_id_and_external_key', if_exists: true
    remove_index :things, name: 'index_things_on_external_key', if_exists: true
    remove_index :things, name: 'index_things_on_external_key_gin', if_exists: true
    # rubocop:disable Rails/BulkChangeTable
    remove_column :things, :external_key, if_exists: true
    remove_column :things, :external_source_id, if_exists: true
    # rubocop:enable Rails/BulkChangeTable
  end

  def down
    # rubocop:disable Rails/BulkChangeTable
    add_column :things, :external_source_id, :uuid, if_not_exists: true
    add_column :things, :external_key, :string, if_not_exists: true
    # rubocop:enable Rails/BulkChangeTable

    # repopulate the columns from the primary syncs
    execute <<~SQL.squish
      UPDATE things t SET
        external_source_id = esp.external_system_id,
        external_key = esp.external_key
      FROM external_system_syncs esp
      WHERE esp.syncable_id = t.id AND esp.syncable_type = 'DataCycleCore::Thing' AND esp.is_primary
    SQL

    add_index :things, [:external_source_id, :external_key], unique: true, name: 'index_things_on_external_source_id_and_external_key', if_not_exists: true
    add_index :things, :external_key, name: 'index_things_on_external_key', if_not_exists: true
    execute 'CREATE INDEX IF NOT EXISTS index_things_on_external_key_gin ON public.things USING gin (external_key public.gin_trgm_ops);'

    execute 'ALTER TABLE external_hashes ADD CONSTRAINT fk_external_hashes_things FOREIGN KEY (external_source_id, external_key) REFERENCES things (external_source_id, external_key) ON DELETE CASCADE NOT VALID;'

    execute to_thing_history_via_columns
    execute delete_external_hashes_trigger_1_via_columns

    execute 'DROP TRIGGER IF EXISTS delete_external_hashes_for_primary_sync_trigger ON public.external_system_syncs;'
    execute 'DROP FUNCTION IF EXISTS public.delete_external_hashes_for_primary_sync_trigger_function();'

    execute <<~SQL.squish
      CREATE OR REPLACE FUNCTION public.delete_things_external_source_trigger_function() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN
      DELETE FROM external_hashes eh WHERE eh.external_source_id = OLD.external_source_id AND eh.external_key = OLD.external_key;
      RETURN NEW;
      END;
      $$;
    SQL

    execute <<~SQL.squish
      CREATE TRIGGER delete_things_external_source_trigger BEFORE UPDATE OF external_source_id, external_key ON public.things FOR EACH ROW
      WHEN ((((old.external_key)::text IS DISTINCT FROM (new.external_key)::text) OR (old.external_source_id IS DISTINCT FROM new.external_source_id)))
      EXECUTE FUNCTION public.delete_things_external_source_trigger_function();
    SQL

    # The old code serves again, and the next run of #up would drop the columns with whatever it writes
    # to them from now on.
    BackfillPrimaryExternalSystemSyncs.new.create_window_triggers
  end

  private

  def to_thing_history_via_primary_sync
    <<~SQL.squish
      CREATE OR REPLACE FUNCTION public.to_thing_history(
          content_id uuid,
          current_locale character varying,
          all_translations boolean DEFAULT false,
          deleted boolean DEFAULT false
        ) RETURNS uuid LANGUAGE plpgsql AS $$
      DECLARE insert_query TEXT;
      new_history_id UUID;
      BEGIN
      SELECT 'INSERT INTO thing_histories (thing_id, deleted_at, external_source_id, external_key, ' || string_agg(column_name, ', ') || ') SELECT t.id, CASE WHEN t.deleted_at IS NOT NULL THEN t.deleted_at WHEN ' || deleted || '::BOOLEAN THEN transaction_timestamp() ELSE NULL END, (SELECT esp.external_system_id FROM external_system_syncs esp WHERE esp.syncable_id = t.id AND esp.syncable_type = ''DataCycleCore::Thing'' AND esp.is_primary LIMIT 1), (SELECT esp.external_key FROM external_system_syncs esp WHERE esp.syncable_id = t.id AND esp.syncable_type = ''DataCycleCore::Thing'' AND esp.is_primary LIMIT 1), ' || string_agg('t.' || column_name, ', ') || ' FROM things t WHERE t.id = ''' || content_id || '''::UUID LIMIT 1 RETURNING id;' INTO insert_query
      FROM information_schema.columns
      WHERE table_name = 'thing_histories'
        AND column_name NOT IN ('id', 'thing_id', 'deleted_at', 'external_source_id', 'external_key');
      EXECUTE insert_query INTO new_history_id;
      IF new_history_id IS NULL THEN RETURN NULL;
      END IF;
      PERFORM to_thing_history_translation (content_id, new_history_id, current_locale, all_translations);
      PERFORM to_concept_content_history (content_id, new_history_id);
      PERFORM to_content_content_history (content_id, new_history_id, current_locale, all_translations, deleted);
      PERFORM to_schedule_history (content_id, new_history_id);
      PERFORM to_content_collection_link_history (content_id, new_history_id);
      PERFORM to_geometry_history (content_id, new_history_id);
      PERFORM to_embedding_history (content_id, new_history_id);
      RETURN new_history_id;
      END;
      $$;
    SQL
  end

  def to_thing_history_via_columns
    <<~SQL.squish
      CREATE OR REPLACE FUNCTION public.to_thing_history(
          content_id uuid,
          current_locale character varying,
          all_translations boolean DEFAULT false,
          deleted boolean DEFAULT false
        ) RETURNS uuid LANGUAGE plpgsql AS $$
      DECLARE insert_query TEXT;
      new_history_id UUID;
      BEGIN
      SELECT 'INSERT INTO thing_histories (thing_id, deleted_at, ' || string_agg(column_name, ', ') || ') SELECT t.id, CASE WHEN t.deleted_at IS NOT NULL THEN t.deleted_at WHEN ' || deleted || '::BOOLEAN THEN transaction_timestamp() ELSE NULL END, ' || string_agg('t.' || column_name, ', ') || ' FROM things t WHERE t.id = ''' || content_id || '''::UUID LIMIT 1 RETURNING id;' INTO insert_query
      FROM information_schema.columns
      WHERE table_name = 'thing_histories'
        AND column_name NOT IN ('id', 'thing_id', 'deleted_at');
      EXECUTE insert_query INTO new_history_id;
      IF new_history_id IS NULL THEN RETURN NULL;
      END IF;
      PERFORM to_thing_history_translation (content_id, new_history_id, current_locale, all_translations);
      PERFORM to_concept_content_history (content_id, new_history_id);
      PERFORM to_content_content_history (content_id, new_history_id, current_locale, all_translations, deleted);
      PERFORM to_schedule_history (content_id, new_history_id);
      PERFORM to_content_collection_link_history (content_id, new_history_id);
      PERFORM to_geometry_history (content_id, new_history_id);
      PERFORM to_embedding_history (content_id, new_history_id);
      RETURN new_history_id;
      END;
      $$;
    SQL
  end

  def delete_external_hashes_trigger_1_via_primary_sync
    <<~SQL.squish
      CREATE OR REPLACE FUNCTION public.delete_external_hashes_trigger_1() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN
      DELETE FROM external_hashes WHERE external_hashes.id IN (
        SELECT eh.id FROM external_hashes eh WHERE EXISTS (
          SELECT 1 FROM old_thing_translations
          INNER JOIN external_system_syncs esp ON esp.syncable_id = old_thing_translations.thing_id AND esp.syncable_type = 'DataCycleCore::Thing' AND esp.is_primary
          WHERE esp.external_system_id = eh.external_source_id AND esp.external_key = eh.external_key AND old_thing_translations.locale = eh.locale
        ) FOR UPDATE
      );
      RETURN NULL;
      END; $$;
    SQL
  end

  def delete_external_hashes_trigger_1_via_columns
    <<~SQL.squish
      CREATE OR REPLACE FUNCTION public.delete_external_hashes_trigger_1() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN
      DELETE FROM external_hashes WHERE external_hashes.id IN (
        SELECT eh.id FROM external_hashes eh WHERE EXISTS (
          SELECT 1 FROM old_thing_translations
          INNER JOIN things ON things.id = old_thing_translations.thing_id
          WHERE things.external_source_id = eh.external_source_id AND things.external_key = eh.external_key AND old_thing_translations.locale = eh.locale
        ) FOR UPDATE
      );
      RETURN NULL;
      END; $$;
    SQL
  end
end
