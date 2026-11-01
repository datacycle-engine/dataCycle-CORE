# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # #52685: OpenRouter refuses images over 10 MB, so the pixies send a web version of an image -- at
  # most 2048 px on its longer edge -- rather than the original a photographer uploaded.
  class ImageWebUrlTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    # A 3000x2000 photo; the dummy app's uploader validations allow 250x200 at most, so they are left
    # out the way ActiveStorageHelper#upload_svg_image widens them.
    def large_image
      image = DataCycleCore::Image.new
      image.file.attach(io: StringIO.new(Vips::Image.black(3000, 2000).write_to_buffer('.jpg')), filename: 'large.jpg', content_type: 'image/jpeg')
      DataCycleCore.stub(:uploader_validations, { image: { format: DataCycleCore::Image.extension_white_list } }.with_indifferent_access) { image.save! }
      image.reload
    end

    test 'the web url serves the image downscaled to at most 2048 px' do
      web_url = large_image.web_url

      assert web_url.start_with?('http'), 'the annotation service fetches it, so it needs a host'

      get URI.parse(web_url).path

      assert_response :success

      served = Vips::Image.new_from_buffer(response.body, '')

      assert_equal [2048, 1365], [served.width, served.height]
    end

    # the upload mask asks the asset, so a wand there sends what the content stores once saved
    test 'an image content stores the web url of its asset' do
      image = large_image
      content = DataCycleCore::TestPreparations.create_content(template_name: 'Bild', data_hash: { name: 'ImageWebUrl', asset: image.id })

      assert_equal image.web_url, content.web_url
    end

    test 'an image without a file has no web url' do
      assert_nil DataCycleCore::Image.new.web_url
    end
  end
end
