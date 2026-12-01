# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # #52851: the annotation of an image's picture by one external system, which the
  # imageDescriptionPixie's computed ALT label and the wands of both image pixies read.
  class ImageAnnotationTest < DataCycleCore::TestCases::ActiveSupportTestCase
    LAVENDER = { 'alt_text' => { 'de' => 'Ein Feld voller Lavendel' }, 'focus_point' => { 'x' => 0.25, 'y' => 0.75 } }.freeze

    before(:all) do
      @system = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'Image-Annotation-Test-System') { |s| s.identifier = 'image-annotation-test-system' }
      @other_system = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'Image-Annotation-Other-System') { |s| s.identifier = 'image-annotation-other-system' }
      @image = DataCycleCore::TestPreparations.create_content(template_name: 'Bild', data_hash: { name: "Annotated #{SecureRandom.hex(4)}", asset: upload_image('test_rgb.jpeg').id })
    end

    # An image whose picture is the supplier's URL: an imported one carries no upload.
    def imported_image(url)
      content = create_content('Artikel', { name: "Imported #{SecureRandom.hex(4)}" })
      content.define_singleton_method(:content_url) { url }
      content
    end

    def row(content, system = @system)
      DataCycleCore::ImageAnnotation.find_by(thing_id: content.id, external_system_id: system.id)
    end

    test 'a picture is identified by the checksum of its upload, else by its URL, never by a model' do
      checksum = @image.asset.file.checksum

      assert_equal Digest::SHA256.hexdigest(checksum), DataCycleCore::ImageAnnotation.picture_digest(@image)
      assert_equal Digest::SHA256.hexdigest('https://supplier.example.org/burg.jpg'), DataCycleCore::ImageAnnotation.picture_digest(imported_image('https://supplier.example.org/burg.jpg'))
      assert_nil DataCycleCore::ImageAnnotation.picture_digest(imported_image(nil))
    end

    test 'an answer is stored with the picture it describes and the system that wrote it' do
      stored = DataCycleCore::ImageAnnotation.store(@image, @system, LAVENDER)

      assert_equal LAVENDER, stored
      assert_equal [DataCycleCore::ImageAnnotation.picture_digest(@image), 'Image-Annotation-Test-System', LAVENDER], row(@image).values_at(:picture_digest, :producer, :data)
    end

    test 'only the annotation of the current picture answers' do
      content = imported_image('https://supplier.example.org/old.jpg')
      DataCycleCore::ImageAnnotation.store(content, @system, LAVENDER)

      assert_equal LAVENDER, DataCycleCore::ImageAnnotation.current(content, @system).data
      assert_nil DataCycleCore::ImageAnnotation.current(content, @other_system), 'another system holds none'

      content.define_singleton_method(:content_url) { 'https://supplier.example.org/new.jpg' }

      assert_nil DataCycleCore::ImageAnnotation.current(content, @system), 'a replaced picture keeps no annotation'
      assert DataCycleCore::ImageAnnotation.annotated?(content, @system), 'of whichever picture'
      assert_not DataCycleCore::ImageAnnotation.annotated?(content, @other_system)
    end

    # CreateImageAnnotations copies the rows of embeddings that recorded no picture, which the old
    # code took as annotations of the current one, too.
    test 'an annotation that records no picture is one of the current picture' do
      DataCycleCore::ImageAnnotation.create!(thing: @image, external_system: @other_system, producer: 'PixieLens', data: LAVENDER)

      assert_equal LAVENDER, DataCycleCore::ImageAnnotation.current(@image, @other_system).data
    end

    test 'nothing answers for a content that is not saved, or without a system' do
      assert_nil DataCycleCore::ImageAnnotation.current(DataCycleCore::Thing.new(template_name: 'Bild'), @system)
      assert_nil DataCycleCore::ImageAnnotation.current(@image, nil)
      assert_nil DataCycleCore::ImageAnnotation.store(DataCycleCore::Thing.new(template_name: 'Bild'), @system, LAVENDER)
      assert_nil DataCycleCore::ImageAnnotation.store(@image, nil, LAVENDER)
    end

    # Each field is replaced as a whole: a German-only answer replaces the alt_text that held English
    # too, and leaves the focus point it does not carry.
    test 'an answer for the same picture replaces the fields it carries and keeps the others' do
      content = imported_image('https://supplier.example.org/burg.jpg')
      DataCycleCore::ImageAnnotation.store(content, @system, LAVENDER.merge('alt_text' => { 'de' => 'Alt', 'en' => 'Old' }))

      stored = DataCycleCore::ImageAnnotation.store(content, @system, { 'alt_text' => { 'de' => 'Neu' }, 'title' => { 'de' => 'Burg' } })

      assert_equal({ 'alt_text' => { 'de' => 'Neu' }, 'title' => { 'de' => 'Burg' }, 'focus_point' => { 'x' => 0.25, 'y' => 0.75 } }, stored)
      assert_equal stored, row(content).data
    end

    test 'an answer for another picture replaces the annotation' do
      content = imported_image('https://supplier.example.org/old.jpg')
      DataCycleCore::ImageAnnotation.store(content, @system, LAVENDER)
      content.define_singleton_method(:content_url) { 'https://supplier.example.org/new.jpg' }

      stored = DataCycleCore::ImageAnnotation.store(content, @system, { 'title' => { 'de' => 'Burg' } })

      assert_equal({ 'title' => { 'de' => 'Burg' } }, stored)
      assert_equal DataCycleCore::ImageAnnotation.picture_digest(content), row(content).picture_digest
    end

    test 'an answer merges into an annotation that records no picture and records it' do
      content = imported_image('https://supplier.example.org/burg.jpg')
      DataCycleCore::ImageAnnotation.create!(thing: content, external_system: @system, producer: 'PixieLens', data: LAVENDER)

      DataCycleCore::ImageAnnotation.store(content, @system, { 'title' => { 'de' => 'Burg' } })

      assert_equal LAVENDER.merge('title' => { 'de' => 'Burg' }), row(content).data
      assert_equal DataCycleCore::ImageAnnotation.picture_digest(content), row(content).picture_digest
    end

    # #51643 credits whoever wrote the text: a row PixieLens wrote and another system answered for
    # since names that system.
    test 'every answer names the system that gave it' do
      content = imported_image('https://supplier.example.org/burg.jpg')
      DataCycleCore::ImageAnnotation.create!(thing: content, external_system: @system, producer: 'PixieLens', data: LAVENDER)

      DataCycleCore::ImageAnnotation.store(content, @system, { 'title' => { 'de' => 'Burg' } })

      assert_equal 'Image-Annotation-Test-System', row(content).producer
    end

    # Inside a content's save, CURRENT_TIMESTAMP is the start of the surrounding transaction and would
    # read as older than the save.
    test 'a stored annotation is stamped with the time of the write' do
      content = imported_image('https://supplier.example.org/burg.jpg')
      before = Time.current.floor(6)

      DataCycleCore::ImageAnnotation.store(content, @system, LAVENDER)

      assert_operator row(content).updated_at, :>=, before
    end

    # MoveImageAnnotationsOffEmbeddings keeps a row newer than the old code's write: a merged answer
    # left at the time of the copy would lose to an older one of the old code.
    test 'an answer merged into a row stamps it with the time of the write' do
      content = imported_image('https://supplier.example.org/burg.jpg')
      travel_to(2.days.ago) { DataCycleCore::ImageAnnotation.store(content, @system, LAVENDER) }
      before = Time.current.floor(6)

      DataCycleCore::ImageAnnotation.store(content, @system, { 'title' => { 'de' => 'Burg' } })

      assert_operator row(content).updated_at, :>=, before
    end

    test 'an annotation goes with its content, and keeps no history' do
      content = imported_image('https://supplier.example.org/burg.jpg')
      DataCycleCore::ImageAnnotation.store(content, @system, LAVENDER)

      content.destroy_content

      assert_not DataCycleCore::ImageAnnotation.exists?(thing_id: content.id)
    end
  end
end
