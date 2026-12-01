# frozen_string_literal: true

require 'digest'

module DataCycleCore
  # The annotation of an image's picture by one external system (#52851): ALT text, title and
  # caption per language, a focus point and tags, which the imageDescriptionPixie's computed ALT
  # label (datacycle-feature-ai_lector, Utility::AnnotationCompute) writes and reads and the wands of
  # both image pixies read (ImageAnnotationConcern). One row per content and system; it goes with
  # either, and keeps no history.
  #
  # A row answers only for the picture it describes (#picture_digest): a replaced picture would
  # otherwise keep the old one's ALT text and focus point. Another system or another model of the
  # same system does not make it stale - only another picture does. A row that records no picture
  # (copied from embeddings by CreateImageAnnotations) is taken as one of the current picture.
  #
  # producer names the system whose answer wrote the texts, which the AI marking of #51643 credits:
  # a row a later data migration hands to another system keeps naming the one that wrote it.
  class ImageAnnotation < ApplicationRecord
    belongs_to :thing, class_name: 'DataCycleCore::Thing', inverse_of: :image_annotations
    belongs_to :external_system, class_name: 'DataCycleCore::ExternalSystem', inverse_of: :image_annotations

    class << self
      # What a row records of the picture it describes: no model, unlike the digest of a vector,
      # which the embedding gem keys by its model as well.
      #
      # @param content [DataCycleCore::Thing]
      # @return [String, nil] the SHA256 of Feature::Concerns::ImageContent.picture_source, nil for an
      #   image without an upload or a URL
      def picture_digest(content)
        source = DataCycleCore::Feature::Concerns::ImageContent.picture_source(content)
        Digest::SHA256.hexdigest(source) if source.present?
      end

      # @param content [DataCycleCore::Thing, nil]
      # @param external_system [DataCycleCore::ExternalSystem, nil] the annotation system
      # @return [DataCycleCore::ImageAnnotation, nil] the row of the content's current picture, nil
      #   for an unsaved content, which can have none yet
      def current(content, external_system)
        return if external_system.blank? || !content.try(:persisted?)

        annotation = find_by(thing_id: content.id, external_system_id: external_system.id)
        annotation if annotation&.describes?(content)
      end

      # Whether +external_system+ annotated this content at all, of whichever picture: under
      # :on_save: new an annotated image is kept current (Feature::ImageDescriptionPixie#ask_on_save?).
      #
      # @param content [DataCycleCore::Thing]
      # @param external_system [DataCycleCore::ExternalSystem, nil]
      # @return [Boolean]
      def annotated?(content, external_system)
        return false if external_system.blank? || !content.try(:persisted?)

        exists?(thing_id: content.id, external_system_id: external_system.id)
      end

      # Stores an answer of +external_system+ in one statement: an answer for another picture
      # replaces the row's data, one for the same picture replaces the fields it carries and keeps
      # the rest - the English ALT text of a replaced picture would otherwise outlive it next to the
      # German one of the new picture. A row that records no picture is merged into and records the
      # answer's. Both digests have to be present to differ: `<>` answers NULL otherwise, and the
      # CASE merges.
      #
      # updated_at is the time of the write, never CURRENT_TIMESTAMP, which inside a content's save is
      # the start of the surrounding transaction.
      #
      # @param content [DataCycleCore::Thing] a saved one
      # @param external_system [DataCycleCore::ExternalSystem] the system that answered, named as the
      #   producer
      # @param data [Hash] the annotation
      # @return [Hash, nil] the annotation the row holds now, nil for an unsaved content or no system
      def store(content, external_system, data)
        return if external_system.blank? || !content.try(:persisted?)

        now = Time.current
        stored = upsert_all(
          [{ thing_id: content.id, external_system_id: external_system.id, picture_digest: picture_digest(content), producer: external_system.name, data:, created_at: now, updated_at: now }],
          unique_by: :index_image_annotations_on_thing_id_and_external_system_id,
          on_duplicate: Arel.sql(<<~SQL.squish),
            data = CASE WHEN image_annotations.picture_digest <> EXCLUDED.picture_digest THEN EXCLUDED.data ELSE image_annotations.data || EXCLUDED.data END,
            picture_digest = COALESCE(EXCLUDED.picture_digest, image_annotations.picture_digest),
            producer = EXCLUDED.producer,
            updated_at = EXCLUDED.updated_at
          SQL
          returning: [:data]
        ).first

        type_for_attribute(:data).deserialize(stored['data']) if stored
      end
    end

    # @param content [DataCycleCore::Thing]
    # @return [Boolean] whether this row describes the content's current picture
    def describes?(content)
      picture_digest.blank? || picture_digest == self.class.picture_digest(content)
    end
  end
end
