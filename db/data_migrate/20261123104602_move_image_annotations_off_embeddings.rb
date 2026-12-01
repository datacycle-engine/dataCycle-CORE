# frozen_string_literal: true

require 'digest'

# Redmine #52851: the second half of CreateImageAnnotations, run after the restart. It copies what
# that migration left out - the annotations whose embeddings row recorded a picture, and what the old
# code annotated between the two - records which picture each of them describes, and leaves
# embeddings and embedding_histories with vectors only. Does nothing in a project that never
# annotated an image.
#
# The digest an embeddings row recorded names the picture along with the annotation system's model
# and vector length (Vectorization#image_digest in datacycle-feature-embedding): one that still
# matches the current picture becomes the model-free ImageAnnotation.picture_digest, one that no
# longer does described an older picture and goes, as the old code would not have read it either.
# Copy and check commit together, as the migration runs in one transaction, so the new code never
# reads such a row unchecked. The histories are cleared as well, since restoring a deleted content
# writes its history rows back into embeddings (Content::Restorable#restore_embedding_histories); the
# annotation itself keeps no history.
class MoveImageAnnotationsOffEmbeddings < ActiveRecord::Migration[8.1]
  BATCH_SIZE = 1_000

  def up
    return say('no image_annotations or embeddings, nothing to move') unless table_exists?(:image_annotations) && table_exists?(:embeddings)

    copy_remaining_annotations
    record_pictures
    keep_vectors_only(:embeddings)
    keep_vectors_only(:embedding_histories) if table_exists?(:embedding_histories)
  end

  def down
  end

  private

  # Copies every annotation CreateImageAnnotations left out: one whose embeddings row recorded its
  # picture, and one the old code wrote after the copy, which replaces the older copy. A row the new
  # code wrote after the old code's last write stays. A replaced row records no picture until
  # #record_pictures checks it: the digest the new code recorded describes the picture it annotated,
  # not the one the old code annotated after it.
  def copy_remaining_annotations
    copied = update(<<~SQL.squish)
      INSERT INTO image_annotations (thing_id, external_system_id, producer, data, created_at, updated_at)
      SELECT embeddings.thing_id, embeddings.external_system_id, external_systems.name, embeddings.data - 'embedding_source', embeddings.created_at, embeddings.updated_at
      FROM embeddings
      INNER JOIN external_systems ON external_systems.id = embeddings.external_system_id
      WHERE COALESCE(embeddings.data, '{}'::jsonb) - 'embedding_source' <> '{}'::jsonb
      ON CONFLICT (thing_id, external_system_id) DO UPDATE
      SET data = EXCLUDED.data, producer = EXCLUDED.producer, picture_digest = NULL, updated_at = EXCLUDED.updated_at
      WHERE image_annotations.updated_at < EXCLUDED.updated_at
    SQL
    say "copied #{copied} annotation(s) that recorded their picture or were written since the copy"
  end

  def record_pictures
    rows = select_rows(<<~SQL.squish)
      SELECT image_annotations.id, image_annotations.thing_id, image_annotations.external_system_id, embeddings.data #>> '{embedding_source,digest}'
      FROM image_annotations
      INNER JOIN embeddings ON embeddings.thing_id = image_annotations.thing_id AND embeddings.external_system_id = image_annotations.external_system_id
      WHERE image_annotations.picture_digest IS NULL AND embeddings.data #>> '{embedding_source,digest}' IS NOT NULL
    SQL
    systems = DataCycleCore::ExternalSystem.where(id: rows.map(&:third).uniq).index_by(&:id)

    recorded, stale = rows.each_slice(BATCH_SIZE).reduce([0, 0]) do |(recorded_count, stale_count), batch|
      pictures, older = record_batch(batch, systems)
      [recorded_count + pictures, stale_count + older]
    end
    say "recorded the picture of #{recorded} annotation(s), deleted #{stale} of an older picture"
  end

  # Only a row that still records no picture is touched: jobs run meanwhile, and one that stored an
  # answer since the read above (ImageAnnotation.store records the picture) is not to lose it.
  #
  # @param batch [Array<Array(String, String, String, String)>] id, thing_id, external_system_id and
  #   the digest the embeddings row recorded
  # @param systems [Hash{String => DataCycleCore::ExternalSystem}]
  # @return [Array(Integer, Integer)] the rows given their picture, the rows deleted
  def record_batch(batch, systems)
    things = DataCycleCore::Thing.where(id: batch.map(&:second)).index_by(&:id)
    pictures = {}
    older = []

    batch.each do |id, thing_id, system_id, stored|
      thing = things[thing_id]
      source = DataCycleCore::Feature::Concerns::ImageContent.picture_source(thing)

      if source.present? && old_digest(systems[system_id], source) == stored
        pictures[id] = DataCycleCore::ImageAnnotation.picture_digest(thing)
      else
        older << id
      end
    end

    [record_digests(pictures), DataCycleCore::ImageAnnotation.where(id: older, picture_digest: nil).delete_all]
  end

  # What datacycle-feature-embedding recorded for an annotation (Vectorization#input_digest): the
  # model and the vector length of the system, then the picture.
  def old_digest(system, source)
    credentials = system&.credentials
    credentials = {} unless credentials.is_a?(::Hash)

    Digest::SHA256.hexdigest([credentials['ai_model'], credentials['dimensions'], source].join("\n"))
  end

  # @param pictures [Hash{String => String}] the picture digest by image_annotations id
  # @return [Integer] the rows given their picture
  def record_digests(pictures)
    return 0 if pictures.empty?

    values = pictures.map { |id, digest| "(#{connection.quote(id)}::uuid, #{connection.quote(digest)})" }.join(', ')
    update("UPDATE image_annotations SET picture_digest = recorded.digest FROM (VALUES #{values}) AS recorded (id, digest) WHERE image_annotations.id = recorded.id AND image_annotations.picture_digest IS NULL")
  end

  # A vector row records what its vector was made from (data.embedding_source) and nothing else;
  # every other key is annotation. A row without a vector held only an annotation.
  def keep_vectors_only(table)
    stripped = update(<<~SQL.squish)
      UPDATE #{table} SET data = CASE WHEN data ? 'embedding_source' THEN jsonb_build_object('embedding_source', data -> 'embedding_source') END
      WHERE embedding IS NOT NULL AND COALESCE(data, '{}'::jsonb) - 'embedding_source' <> '{}'::jsonb
    SQL
    deleted = delete("DELETE FROM #{table} WHERE embedding IS NULL")
    say "#{table}: removed the annotation from #{stripped} row(s), deleted #{deleted} row(s) without a vector"
  end
end
