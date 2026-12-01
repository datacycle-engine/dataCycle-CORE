# frozen_string_literal: true

# Redmine #47886: what a language model answered about a duplicate candidate pair, kept so an
# unchanged pair is never asked twice. Keyed by the unordered pair and the rule that asked, as
# thing_duplicates is by pair and method; the duplicate_candidates view shows the reason of a
# confirmed pair on that rule's row, and so only while the rule pairs the two.
class CreateDuplicateJudgements < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL.squish
      CREATE TABLE IF NOT EXISTS duplicate_judgements (
        id uuid DEFAULT gen_random_uuid() NOT NULL PRIMARY KEY,
        thing_id uuid NOT NULL REFERENCES things (id) ON DELETE CASCADE,
        thing_duplicate_id uuid NOT NULL REFERENCES things (id) ON DELETE CASCADE,
        thing_ids uuid[] GENERATED ALWAYS AS (ARRAY[LEAST(thing_id, thing_duplicate_id), GREATEST(thing_id, thing_duplicate_id)]) STORED,
        duplicate_method character varying NOT NULL,
        external_system_id uuid NOT NULL REFERENCES external_systems (id) ON DELETE CASCADE,
        model character varying,
        prompt_version character varying,
        thing_digest character varying,
        thing_duplicate_digest character varying,
        schedule_digest character varying,
        geo_distance integer,
        confirmed boolean NOT NULL,
        confidence integer,
        reason text,
        created_at timestamp without time zone DEFAULT now() NOT NULL,
        updated_at timestamp without time zone DEFAULT now() NOT NULL,
        CONSTRAINT duplicate_judgements_of_two_things CHECK (thing_id <> thing_duplicate_id)
      );

      CREATE UNIQUE INDEX IF NOT EXISTS index_duplicate_judgements_on_thing_ids_and_duplicate_method ON duplicate_judgements (thing_ids, duplicate_method);
      CREATE INDEX IF NOT EXISTS index_duplicate_judgements_on_thing_id ON duplicate_judgements (thing_id);
      CREATE INDEX IF NOT EXISTS index_duplicate_judgements_on_thing_duplicate_id ON duplicate_judgements (thing_duplicate_id);
      CREATE INDEX IF NOT EXISTS index_duplicate_judgements_on_external_system_id ON duplicate_judgements (external_system_id);

      CREATE OR REPLACE VIEW duplicate_candidates AS
      SELECT thing_duplicates.thing_duplicate_id AS duplicate_id,
        thing_duplicates.thing_id AS original_id,
        thing_duplicates.score,
        thing_duplicates.method AS duplicate_method,
        thing_duplicates.id AS thing_duplicate_id,
        thing_duplicates.false_positive,
        duplicate_judgements.reason
      FROM thing_duplicates
      LEFT OUTER JOIN duplicate_judgements ON duplicate_judgements.thing_ids = thing_duplicates.thing_ids AND duplicate_judgements.duplicate_method = thing_duplicates.method AND duplicate_judgements.confirmed
      UNION ALL
      SELECT thing_duplicates.thing_id AS duplicate_id,
        thing_duplicates.thing_duplicate_id AS original_id,
        thing_duplicates.score,
        thing_duplicates.method AS duplicate_method,
        thing_duplicates.id AS thing_duplicate_id,
        thing_duplicates.false_positive,
        duplicate_judgements.reason
      FROM thing_duplicates
      LEFT OUTER JOIN duplicate_judgements ON duplicate_judgements.thing_ids = thing_duplicates.thing_ids AND duplicate_judgements.duplicate_method = thing_duplicates.method AND duplicate_judgements.confirmed;
    SQL
  end

  def down
    execute <<~SQL.squish
      DROP VIEW IF EXISTS duplicate_candidates;

      CREATE VIEW duplicate_candidates AS
      SELECT thing_duplicates.thing_duplicate_id AS duplicate_id,
        thing_duplicates.thing_id AS original_id,
        thing_duplicates.score,
        thing_duplicates.method AS duplicate_method,
        thing_duplicates.id AS thing_duplicate_id,
        thing_duplicates.false_positive
      FROM thing_duplicates
      UNION ALL
      SELECT thing_duplicates.thing_id AS duplicate_id,
        thing_duplicates.thing_duplicate_id AS original_id,
        thing_duplicates.score,
        thing_duplicates.method AS duplicate_method,
        thing_duplicates.id AS thing_duplicate_id,
        thing_duplicates.false_positive
      FROM thing_duplicates;

      DROP TABLE IF EXISTS duplicate_judgements;
    SQL
  end
end
