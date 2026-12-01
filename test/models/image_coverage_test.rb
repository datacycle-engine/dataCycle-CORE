# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Coverage for DataCycleCore::Image: version variants, validators and helpers.
  class ImageCoverageTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @image = upload_image('test_rgb.jpeg')
    end

    def image_path(name)
      File.join(DataCycleCore::TestPreparations::ASSETS_PATH, 'images', name)
    end

    def pending_upload(name, io = File.open(image_path(name)))
      DataCycleCore::Image.new.tap { |image| image.file.attach(io:, filename: name) }
    end

    def error_paths(image)
      image.errors.details[:file].pluck(:path)
    end

    def failing_file
      Class.new {
        def attached? = true
        def variable? = true
        def variant(*) = raise('variant generation failed')
      }.new
    end

    test 'version helpers generate variants for an attached file' do
      assert_not_nil @image.thumb_preview
      assert_not_nil @image.web
      assert_not_nil @image.default
      assert_not_nil @image.dynamic({ 'width' => 50, 'height' => 50 })
      assert_not_nil @image.dynamic({})
    end

    test 'version helpers instrument and return nil when variant generation fails' do
      failures = []

      ActiveSupport::Notifications.subscribed(->(*, payload) { failures << payload[:version] }, 'asset_version_generation_failed.datacycle') do
        @image.stub(:file, failing_file) do
          assert_nil @image.thumb_preview
          assert_nil @image.web
          assert_nil @image.default
          assert_nil @image.dynamic({ 'width' => 50 })
        end
      end

      assert_equal ['thumb_preview', 'web', 'default', 'dynamic'], failures
    end

    test 'version helpers skip a file ActiveStorage cannot vary, without reporting a failure' do
      failures = []

      ActiveSupport::Notifications.subscribed(->(*, payload) { failures << payload[:version] }, 'asset_version_generation_failed.datacycle') do
        svg = upload_svg_image 'test_transparent.svg'

        assert_nil svg.thumb_preview
        assert_nil svg.web
        assert_nil svg.default
        assert_nil svg.dynamic({ 'width' => 50 })
      end

      assert_empty failures
    end

    test 'version helpers build no version of a bmp, which libvips cannot open, without reporting a failure' do
      failures = []

      ActiveSupport::Notifications.subscribed(->(*, payload) { failures << payload[:version] }, 'asset_version_generation_failed.datacycle') do
        bmp = upload_image('test_rgb.bmp')

        assert_nil bmp.thumb_preview
        assert_nil bmp.web
        assert_nil bmp.default
        assert_nil bmp.dynamic({ 'width' => 50 })
      end

      assert_empty failures
    end

    test 'version helpers serve the version of a bmp built while libvips still opened it' do
      bmp = upload_image('test_rgb.bmp')
      built = bmp.file.variant(format: 'jpeg')
      bmp.file.blob.variant_records.create!(variation_digest: built.variation.digest)
        .image.attach(io: File.open(image_path('test_rgb.jpeg')), filename: 'test_rgb.jpeg')

      assert_equal built.key, bmp.default&.key
    end

    test 'format_for_transformation falls back to the default mime type' do
      @image.stub(:content_type, 'image/tiff') do
        assert_equal('jpeg', @image.send(:format_for_transformation))
      end
    end

    test 'duplicate_candidates are empty without a phash' do
      fresh = DataCycleCore::Image.find(@image.id)

      fresh.stub(:duplicate_check, {}) do
        assert_empty fresh.duplicate_candidates
        assert_empty fresh.duplicate_candidates_with_score
      end
    end

    test 'metadata_from_blob returns an empty hash when there is no pending attachment' do
      assert_equal({}, @image.send(:metadata_from_blob))
    end

    test 'metadata_from_blob keeps the ExifTool metadata of an svg, which libvips refuses' do
      assert_raises(Vips::Error) { Vips::Image.new_from_file(image_path('test_transparent.svg')) }

      svg = upload_svg_image('test_transparent.svg')

      assert_equal(200, svg.metadata['ImageWidth'])
      assert_equal(150, svg.metadata['ImageHeight'])
    end

    test 'resolution_validation flags images outside the configured resolution' do
      max_errors = DataCycleCore::Image.find(@image.id)
      max_errors.resolution_validation({ max: 1 })

      assert_equal(['uploader.validation.resolution.max'], error_paths(max_errors))

      min_errors = DataCycleCore::Image.find(@image.id)
      min_errors.resolution_validation({ min: 999_999_999 })

      assert_equal(['uploader.validation.resolution.min'], error_paths(min_errors))
    end

    test 'resolution_validation names the configured minimum' do
      image = DataCycleCore::Image.find(@image.id)
      image.resolution_validation({ min: 999_999_999 })

      assert_equal(999_999_999, image.errors.details[:file].sole.dig(:substitutions, :data, :value))
    end

    test 'resolution_validation reads a pending upload' do
      new_image = pending_upload('test_rgb.jpeg')
      new_image.resolution_validation({ max: 1 })

      assert_equal(['uploader.validation.resolution.max'], error_paths(new_image))
    end

    test 'resolution_validation reads an uploaded file' do
      uploaded = Rack::Test::UploadedFile.new(image_path('test_rgb.jpeg'), 'image/jpeg')
      new_image = DataCycleCore::Image.new
      new_image.file.attach(uploaded)
      new_image.resolution_validation({ max: 1 })

      assert_equal(['uploader.validation.resolution.max'], error_paths(new_image))
    end

    test 'resolution_validation reads a remote download under 10 KB, which OpenURI hands over as a StringIO' do
      download = pending_upload('test_rgb.jpeg', StringIO.new(File.binread(image_path('test_rgb.jpeg'))))
      download.resolution_validation({ max: 1 })

      assert_equal(['uploader.validation.resolution.max'], error_paths(download))
    end

    test 'resolution_validation and dimensions_validation read a bmp, which libvips refuses' do
      bmp = pending_upload('test_rgb.bmp')
      bmp.resolution_validation({ min: 200 * 150, max: 200 * 150 })
      bmp.dimensions_validation({ landscape: { min: { width: 200, height: 150 }, max: { width: 200, height: 150 } } })

      assert_empty(error_paths(bmp))
    end

    test 'resolution_validation and dimensions_validation leave out an svg, which scales to any size' do
      svg = pending_upload('test_transparent.svg')
      svg.resolution_validation({ max: 1 })
      svg.dimensions_validation({ landscape: { max: { width: 1 } }, portrait: { max: { width: 1 } } })

      assert_empty(error_paths(svg))
    end

    test 'resolution_validation rescues unreadable files' do
      broken = pending_upload('broken.jpg', StringIO.new('not an image'))
      broken.resolution_validation({ max: 1 })

      assert_equal(['uploader.validation.invalid_file'], error_paths(broken))
    end

    test 'dimensions_validation flags a landscape image below the minimum bounds' do
      image = DataCycleCore::Image.find(@image.id)
      image.dimensions_validation({
        'jpeg' => { max: { width: 1, height: 1 } },
        landscape: { min: { width: 999_999, height: 999_999 } }
      })

      assert_equal(['uploader.validation.dimensions.landscape.min.width', 'uploader.validation.dimensions.landscape.min.height'], error_paths(image))
    end

    test 'dimensions_validation flags a portrait image below the minimum bounds' do
      portrait = upload_image('test_rgb_portrait.jpeg')
      portrait.dimensions_validation({ portrait: { min: { width: 999_999, height: 999_999 } } })

      assert_equal(['uploader.validation.dimensions.portrait.min.width', 'uploader.validation.dimensions.portrait.min.height'], error_paths(portrait))
    end

    test 'dimensions_validation checks a photo turned by its EXIF orientation as displayed' do
      rotated = pending_upload('test_rgb_rotated.jpeg')
      rotated.dimensions_validation({ landscape: { min: { width: 999_999 } }, portrait: { max: { height: 199 } } })

      assert_equal(['uploader.validation.dimensions.portrait.max.height'], error_paths(rotated))
    end

    test 'dimensions_validation rescues unreadable files' do
      broken = pending_upload('broken.jpg', StringIO.new('not an image'))
      broken.dimensions_validation({ landscape: { min: { width: 1 } } })

      assert_equal(['uploader.validation.invalid_file'], error_paths(broken))
    end
  end
end
