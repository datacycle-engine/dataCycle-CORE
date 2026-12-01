# frozen_string_literal: true

require 'test_helper'
require DataCycleCore::Engine.root.join('db', 'migrate', '20261123103540_create_image_annotations')

module DataCycleCore
  # #52851: the annotations move out of embeddings before the restart, so the new code finds them
  # the moment it starts. The copy is what an `up` on an already migrated database runs again.
  class CreateImageAnnotationsMigrationTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @annotation_system = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'Copy-Annotation-System') { |s| s.identifier = 'copy-annotation-system' }
      @vector_space = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'Copy-Vector-Space') { |s| s.identifier = 'copy-vector-space' }
    end

    setup do
      @content = create_content('Artikel', { name: "Copy #{SecureRandom.hex(4)}" })
    end

    def migrate
      migration = CreateImageAnnotations.new
      migration.suppress_messages { migration.up }
    end

    def embedding(system, data:, vector: nil, updated_at: 2.days.ago)
      DataCycleCore::Embedding.create!(thing: @content, external_system: system, data:, embedding: vector, dimensions: vector&.size, updated_at:)
    end

    test 'an annotation is copied, credited to its system, a vector row is not' do
      written = 2.days.ago.floor(6)
      # what the old code wrote where it knew no digest of the picture
      embedding(@annotation_system, data: { 'alt_text' => { 'de' => 'Burg' }, 'embedding_source' => {} }, updated_at: written)
      embedding(@vector_space, data: { 'embedding_source' => { 'model' => 'm', 'digest' => 'def' } }, vector: [0.6, 0.8])

      migrate

      annotations = DataCycleCore::ImageAnnotation.where(thing_id: @content.id)

      assert_equal [[@annotation_system.id, 'Copy-Annotation-System', nil, { 'alt_text' => { 'de' => 'Burg' } }]],
                   annotations.pluck(:external_system_id, :producer, :picture_digest, :data)
      assert_equal written, annotations.first.updated_at
    end

    test 'an annotation that recorded its picture is left to the data migration' do
      embedding(@annotation_system, data: { 'alt_text' => { 'de' => 'Burg' }, 'embedding_source' => { 'digest' => 'abc' } }, vector: [0.6, 0.8])

      migrate

      assert_not DataCycleCore::ImageAnnotation.exists?(thing_id: @content.id)
    end

    # PixieLens answered its vector along with the annotation, on one row (KW).
    test 'an annotation that shares its row with a vector is copied as well' do
      embedding(@annotation_system, data: { 'title' => { 'de' => 'Burg' } }, vector: [0.6, 0.8])

      migrate

      assert_equal({ 'title' => { 'de' => 'Burg' } }, DataCycleCore::ImageAnnotation.find_by(thing_id: @content.id).data)
    end

    test 'a row the new code wrote already is kept' do
      embedding(@annotation_system, data: { 'title' => { 'de' => 'Alt' } })
      DataCycleCore::ImageAnnotation.create!(thing: @content, external_system: @annotation_system, producer: 'New', picture_digest: 'xyz', data: { 'title' => { 'de' => 'Neu' } })

      migrate

      assert_equal [['New', 'xyz', { 'title' => { 'de' => 'Neu' } }]], DataCycleCore::ImageAnnotation.where(thing_id: @content.id).pluck(:producer, :picture_digest, :data)
    end
  end
end
