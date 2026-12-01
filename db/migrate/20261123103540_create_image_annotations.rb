# frozen_string_literal: true

# Redmine #52851: the annotation of an image's picture - ALT text, title, caption, focus point, tags -
# moves out of embeddings, where datacycle-feature-embedding kept it on the row of the annotation
# system, into a table of its own (DataCycleCore::ImageAnnotation). A row that recorded no picture is
# copied before the restart, so the new code finds it the moment it starts, as an annotation of the
# current picture - which the old code took it for as well - credited to the system whose answer
# wrote it. A row that recorded its picture is left to the data migration
# MoveImageAnnotationsOffEmbeddings, which checks it against the current picture first: copied here,
# it would count as the current picture's until then, and an image whose picture had been replaced
# would compute its ALT label from the old picture's annotation. The price: until then such an image
# reads as not annotated, so a wand, or a save allowed to ask, pays for a new annotation.
#
# Outside a transaction: the foreign keys lock things and external_systems against writes until the
# transaction that creates them ends, which the copy of every annotated row would draw out while the
# old code still serves. Both statements are safe to run again.
class CreateImageAnnotations < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def up
    execute <<~SQL.squish
      CREATE TABLE IF NOT EXISTS image_annotations (
        id uuid DEFAULT gen_random_uuid() NOT NULL PRIMARY KEY,
        thing_id uuid NOT NULL REFERENCES things (id) ON DELETE CASCADE,
        external_system_id uuid NOT NULL REFERENCES external_systems (id) ON DELETE CASCADE,
        picture_digest character varying,
        producer character varying,
        data jsonb DEFAULT '{}'::jsonb NOT NULL,
        created_at timestamp without time zone DEFAULT now() NOT NULL,
        updated_at timestamp without time zone DEFAULT now() NOT NULL
      );

      CREATE UNIQUE INDEX IF NOT EXISTS index_image_annotations_on_thing_id_and_external_system_id ON image_annotations (thing_id, external_system_id);
      CREATE INDEX IF NOT EXISTS index_image_annotations_on_external_system_id ON image_annotations (external_system_id);
    SQL

    return say('no embeddings, nothing to copy') unless table_exists?(:embeddings)

    execute <<~SQL.squish
      INSERT INTO image_annotations (thing_id, external_system_id, producer, data, created_at, updated_at)
      SELECT embeddings.thing_id, embeddings.external_system_id, external_systems.name, embeddings.data - 'embedding_source', embeddings.created_at, embeddings.updated_at
      FROM embeddings
      INNER JOIN external_systems ON external_systems.id = embeddings.external_system_id
      WHERE COALESCE(embeddings.data, '{}'::jsonb) - 'embedding_source' <> '{}'::jsonb
        AND embeddings.data #>> '{embedding_source,digest}' IS NULL
      ON CONFLICT (thing_id, external_system_id) DO NOTHING
    SQL
  end

  def down
    execute 'DROP TABLE IF EXISTS image_annotations'
  end
end
