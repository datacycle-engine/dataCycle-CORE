# frozen_string_literal: true

require 'test_helper'
require DataCycleCore::Engine.root.join('db', 'data_migrate', '20261123104602_move_image_annotations_off_embeddings')

module DataCycleCore
  # #52851: after the restart, the annotations copied before it learn which picture they describe,
  # and embeddings and embedding_histories keep vectors only.
  class MoveImageAnnotationsOffEmbeddingsMigrationTest < DataCycleCore::TestCases::ActiveSupportTestCase
    MODEL = 'google/gemini-3.1-flash-lite'
    ANNOTATION = { 'alt_text' => { 'de' => 'Ein Feld voller Lavendel' } }.freeze

    before(:all) do
      @vision_model = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'Move-Vision-Model') { |s| s.identifier = 'move-vision-model' }
      @vision_model.update!(credentials: { 'host' => 'https://openrouter.ai/api', 'ai_model' => MODEL })
      # PixieLens' credentials name neither a model nor a vector length
      @pixie_lens = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'Move-PixieLens') { |s| s.identifier = 'move-pixie-lens' }
      @pixie_lens.update!(credentials: { 'host' => 'https://pixielens.example.org', 'key' => 'secret' })
      @vector_space = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'Move-Vector-Space') { |s| s.identifier = 'move-vector-space' }
    end

    setup do
      @image = create_content('Bild', { name: "Move #{SecureRandom.hex(4)}", asset: upload_image('test_rgb.jpeg').id })
      @checksum = @image.asset.file.checksum
    end

    def migrate
      migration = MoveImageAnnotationsOffEmbeddings.new
      migration.suppress_messages { migration.up }
    end

    # An image Canto or Wikidata delivered: no upload, the supplier's URL.
    def imported_image(url)
      content = create_content('Bild', { name: "Move imported #{SecureRandom.hex(4)}" })
      content.update_columns(metadata: (content.metadata || {}).merge('content_url' => url))
      content.reload
    end

    # What Vectorization#image_digest recorded in datacycle-feature-embedding: the model and the
    # vector length of the system along with the picture.
    def old_digest(system, source)
      credentials = system.credentials.to_h
      Digest::SHA256.hexdigest([credentials['ai_model'], credentials['dimensions'], source].join("\n"))
    end

    def embedding(content, system, data:, vector: nil, updated_at: 2.days.ago)
      DataCycleCore::Embedding.create!(thing: content, external_system: system, data:, embedding: vector, dimensions: vector&.size, updated_at:)
    end

    # The row CreateImageAnnotations copied before the restart.
    def copied(content, system, data: ANNOTATION, updated_at: 2.days.ago)
      DataCycleCore::ImageAnnotation.create!(thing: content, external_system: system, producer: system.name, data:, updated_at:)
    end

    def annotation(content, system)
      DataCycleCore::ImageAnnotation.find_by(thing_id: content.id, external_system_id: system.id)
    end

    test 'an annotation of the current picture records it, without the model' do
      embedding(@image, @vision_model, data: ANNOTATION.merge('embedding_source' => { 'digest' => old_digest(@vision_model, @checksum) }))

      migrate

      assert_equal Digest::SHA256.hexdigest(@checksum), annotation(@image, @vision_model).picture_digest
      assert_equal ANNOTATION, DataCycleCore::ImageAnnotation.current(@image, @vision_model).data
    end

    # Kärnten Werbung's Canto images: PixieLens, keyed by the supplier's URL.
    test 'an annotation of a system without a model matches by the supplier url' do
      url = 'https://canto.example.org/direct/image/abc/original'
      image = imported_image(url)
      embedding(image, @pixie_lens, data: ANNOTATION.merge('embedding_source' => { 'digest' => old_digest(@pixie_lens, url) }), vector: [0.6, 0.8])

      migrate

      assert_equal Digest::SHA256.hexdigest(url), annotation(image, @pixie_lens).picture_digest
    end

    test 'an annotation of an older picture goes' do
      embedding(@image, @vision_model, data: ANNOTATION.merge('embedding_source' => { 'digest' => old_digest(@vision_model, 'the old picture') }))

      migrate

      assert_nil annotation(@image, @vision_model)
    end

    # Rows stored before rows recorded their picture count as the current picture's, as they did.
    test 'an annotation that recorded no picture stays the current picture\'s' do
      embedding(@image, @vision_model, data: ANNOTATION)
      copied(@image, @vision_model)

      migrate

      assert_nil annotation(@image, @vision_model).picture_digest
      assert_equal ANNOTATION, DataCycleCore::ImageAnnotation.current(@image, @vision_model).data
    end

    test 'what the old code annotated after the copy is taken over' do
      newer = { 'alt_text' => { 'de' => 'Lavendel im Abendlicht' } }
      embedding(@image, @vision_model, data: newer.merge('embedding_source' => { 'digest' => old_digest(@vision_model, @checksum) }), updated_at: 1.hour.ago)
      copied(@image, @vision_model, updated_at: 2.days.ago)
      other = imported_image('https://supplier.example.org/burg.jpg')
      embedding(other, @vision_model, data: ANNOTATION)

      migrate

      assert_equal [newer, Digest::SHA256.hexdigest(@checksum)], annotation(@image, @vision_model).values_at(:data, :picture_digest)
      assert_equal [ANNOTATION, 'Move-Vision-Model'], annotation(other, @vision_model).values_at(:data, :producer)
    end

    test 'an annotation the new code wrote is kept' do
      embedding(@image, @vision_model, data: ANNOTATION.merge('embedding_source' => { 'digest' => old_digest(@vision_model, 'the old picture') }))
      fresh = { 'alt_text' => { 'de' => 'Neu' } }
      DataCycleCore::ImageAnnotation.store(@image, @vision_model, fresh)

      migrate

      assert_equal fresh, annotation(@image, @vision_model).data
      assert_equal Digest::SHA256.hexdigest(@checksum), annotation(@image, @vision_model).picture_digest
    end

    # Old and new code write side by side while the restart runs: what the old code wrote over an
    # answer of the new code is checked like any other row of the old code, not vouched for by the
    # digest of the picture the new code annotated.
    test 'what the old code wrote over an answer of the new code records the picture it describes' do
      image = imported_image('https://supplier.example.org/before.jpg')
      travel_to(1.hour.ago) { DataCycleCore::ImageAnnotation.store(image, @vision_model, { 'alt_text' => { 'de' => 'Vorher' } }) }
      replaced = 'https://supplier.example.org/after.jpg'
      image.update_columns(metadata: image.metadata.merge('content_url' => replaced))
      embedding(image, @vision_model, data: ANNOTATION.merge('embedding_source' => { 'digest' => old_digest(@vision_model, replaced) }), updated_at: 1.minute.ago)

      migrate

      assert_equal [ANNOTATION, Digest::SHA256.hexdigest(replaced)], annotation(image, @vision_model).values_at(:data, :picture_digest)
    end

    test 'what the old code wrote of an older picture over an answer of the new code goes' do
      travel_to(1.hour.ago) { DataCycleCore::ImageAnnotation.store(@image, @vision_model, { 'alt_text' => { 'de' => 'Neu' } }) }
      embedding(@image, @vision_model, data: ANNOTATION.merge('embedding_source' => { 'digest' => old_digest(@vision_model, 'the old picture') }), updated_at: 1.minute.ago)

      migrate

      assert_nil annotation(@image, @vision_model)
    end

    test 'embeddings keep only what their vectors record, and rows without a vector go' do
      source = { 'model' => 'm', 'digest' => 'abc' }
      shared = embedding(@image, @pixie_lens, data: ANNOTATION.merge('embedding_source' => source), vector: [0.6, 0.8])
      plain = embedding(@image, @vector_space, data: { 'embedding_source' => source }, vector: [0.8, 0.6])
      without_source = embedding(imported_image('https://supplier.example.org/a.jpg'), @pixie_lens, data: ANNOTATION, vector: [0.6, 0.8])
      annotation_only = embedding(@image, @vision_model, data: ANNOTATION)

      migrate

      assert_equal({ 'embedding_source' => source }, shared.reload.data)
      assert_equal({ 'embedding_source' => source }, plain.reload.data)
      assert_nil without_source.reload.data
      assert_not DataCycleCore::Embedding.exists?(annotation_only.id)
    end

    # Jobs run while the migration does: what one stored between the migration's read and its batch
    # (ImageAnnotation.store records the picture) stays, neither deleted nor stamped with another digest.
    test 'an annotation stored since the migration read it is left as it is' do
      row = copied(@image, @vision_model)
      row.update_columns(picture_digest: 'stored since')
      migration = MoveImageAnnotationsOffEmbeddings.new
      systems = { @vision_model.id => @vision_model }

      migration.send(:record_batch, [[row.id, @image.id, @vision_model.id, old_digest(@vision_model, 'the old picture')]], systems)
      migration.send(:record_batch, [[row.id, @image.id, @vision_model.id, old_digest(@vision_model, @checksum)]], systems)

      assert_equal 'stored since', row.reload.picture_digest
    end

    # A restored content writes its history rows back into embeddings (Content::Restorable), which
    # would bring the annotations back there.
    test 'embedding histories likewise keep vectors only' do
      content = create_content('Bild', { name: "Move history #{SecureRandom.hex(4)}" })
      update_content(content, { name: "Move history renamed #{SecureRandom.hex(4)}" })
      history = content.histories.first
      source = { 'model' => 'm', 'digest' => 'abc' }
      vector = DataCycleCore::EmbeddingHistory.create!(thing_history: history, external_system: @pixie_lens, embedding: [0.6, 0.8], dimensions: 2, data: ANNOTATION.merge('embedding_source' => source))
      annotation_only = DataCycleCore::EmbeddingHistory.create!(thing_history: history, external_system: @vision_model, data: ANNOTATION)

      migrate

      assert_equal({ 'embedding_source' => source }, vector.reload.data)
      assert_not DataCycleCore::EmbeddingHistory.exists?(annotation_only.id)
    end
  end
end
