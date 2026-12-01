# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ImageProxyTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include ActiveJob::TestHelper

    before(:all) do
      @image_proxy_config = DataCycleCore.features[:image_proxy].deep_dup
    end

    test 'image proxy enabled' do
      DataCycleCore.features[:image_proxy][:enabled] = true
      DataCycleCore::Feature::ImageProxy.reload

      assert_predicate DataCycleCore::Feature::ImageProxy, :enabled?

      image = upload_image 'test_rgb.jpeg'
      content = DataCycleCore::TestPreparations.create_content(template_name: 'Bild', data_hash: { name: 'Test Bild 1', asset: image.id })

      validate_proxy_urls(DataCycleCore::Feature::ImageProxy.config, content)

      # unknown variant or variant with incorrect configuration must return nil
      assert_nil(DataCycleCore::Feature::ImageProxy.process_image(content:, variant: 'dynamic'))
      assert_nil(DataCycleCore::Feature::ImageProxy.process_image(content:, variant: 'unkown'))
    end

    test 'image proxy disabled' do
      DataCycleCore.features[:image_proxy][:enabled] = false
      DataCycleCore::Feature::ImageProxy.reload

      assert_not DataCycleCore::Feature::ImageProxy.enabled?

      image = upload_image 'test_rgb.jpeg'
      content = DataCycleCore::TestPreparations.create_content(template_name: 'Bild', data_hash: { name: 'Test Bild 1', asset: image.id })

      config = DataCycleCore::Feature::ImageProxy.config

      config.each_key do |variant|
        assert_nil DataCycleCore::Feature::ImageProxy.process_image(content:, variant:)
      end
    end

    test 'image proxy can handle local and external things' do
      DataCycleCore.features[:image_proxy][:enabled] = true
      DataCycleCore::Feature::ImageProxy.reload

      assert_predicate DataCycleCore::Feature::ImageProxy, :enabled?

      # local content
      image = upload_image 'test_rgb.jpeg'
      content = DataCycleCore::TestPreparations.create_content(template_name: 'Bild', data_hash: { name: 'Test Bild 1', asset: image.id })

      validate_proxy_urls(DataCycleCore::Feature::ImageProxy.config, content)

      external_content = DataCycleCore::TestPreparations.create_content(template_name: 'Bild', data_hash: { name: 'Test Bild 2', content_url: 'https://url.to.image/image.png' })
      external_content.update_columns(external_source_id: DataCycleCore::ExternalSystem.first.id, external_key: 'external_image_key')

      assert_predicate external_content, :external?

      validate_proxy_urls(DataCycleCore::Feature::ImageProxy.config, content)
    end

    test 'image proxy leaves the format of an svg off the url, only an explicit format rasterizes it' do
      DataCycleCore.features[:image_proxy][:enabled] = true
      DataCycleCore::Feature::ImageProxy.reload

      svg = upload_svg_image 'test_transparent.svg'
      svg_content = DataCycleCore::TestPreparations.create_content(template_name: 'Bild', data_hash: { name: 'Test SVG', asset: svg.id })
      jpeg_content = DataCycleCore::TestPreparations.create_content(template_name: 'Bild', data_hash: { name: 'Test Bild 1', asset: upload_image('test_rgb.jpeg').id })

      DataCycleCore::Feature::ImageProxy.config.each_key do |variant|
        next if variant == 'dynamic'

        assert_empty File.extname(DataCycleCore::Feature::ImageProxy.process_image(content: svg_content, variant:))
      end

      assert_equal '.jpeg', File.extname(DataCycleCore::Feature::ImageProxy.process_image(content: jpeg_content, variant: 'default'))

      png_url = DataCycleCore::Feature::ImageProxy.process_image(
        content: svg_content,
        variant: 'dynamic',
        image_processing: { 'resize_type' => 'fit', 'width' => 100, 'height' => 100, 'enlarge' => 0, 'gravity' => 'ce', 'format' => 'png' }
      )

      assert_equal '.png', File.extname(png_url)
    end

    # dc:originalUrl lets a client with an image proxy of its own crop from the source instead of
    # from the default variant, which imgproxy first renders at full size (#52392).
    test 'original variant names the unprocessed source, with the cachebuster of the content' do
      DataCycleCore.features[:image_proxy][:enabled] = true
      DataCycleCore::Feature::ImageProxy.reload
      content = DataCycleCore::TestPreparations.create_content(template_name: 'Bild', data_hash: { name: 'Test Original Bild', content_url: 'https://url.to.image/original.jpg' })

      assert_equal(
        "#{Rails.application.config.asset_host}/things/#{content.id}/asset/content?cachebuster=#{content.cache_valid_since.to_i}",
        DataCycleCore::Feature::ImageProxy.process_image(content:, variant: 'original')
      )
    end

    def validate_proxy_urls(config, content)
      allowed_schemes = ['http', 'https']

      config.each do |variant, processing|
        next if variant == 'dynamic'

        proxy_url = DataCycleCore::Feature::ImageProxy.process_image(content:, variant:)

        assert_includes allowed_schemes, Addressable::URI.parse(proxy_url).scheme
        assert_equal(proxy_url, DataCycleCore::Feature::ImageProxy.process_image(content:, variant:, image_processing: processing&.dig('processing')))
      end

      # testing dynamic url
      dynamic_url = DataCycleCore::Feature::ImageProxy.process_image(
        content:,
        variant: 'dynamic',
        image_processing: {
          'resize_type' => 'fit',
          'width' => 2048,
          'height' => 2048,
          'enlarge' => 0,
          'gravity' => 'ce',
          'format' => 'png'
        }
      )

      assert_includes allowed_schemes, Addressable::URI.parse(dynamic_url).scheme
    end

    def teardown
      DataCycleCore.features[:image_proxy][:enabled] = @image_proxy_config[:enabled].dup
      DataCycleCore.features[:image_proxy][:frontend] = @image_proxy_config[:frontend].deep_dup
      DataCycleCore::Feature::ImageProxy.reload
    end
  end
end
