# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Assets
    class ImageSharpeningTest < DataCycleCore::TestCases::ActiveSupportTestCase
      SOURCE = File.join(DataCycleCore::TestPreparations::ASSETS_PATH, 'images', 'test_rgb.jpeg')

      test 'a resize sharpens as image_processing 1.x did, unless sharpen: false is passed' do
        sharpened = resized_pixels(sharpen: true)

        assert_equal sharpened, resized_pixels
        assert_not_equal sharpened, resized_pixels(sharpen: false)
      end

      private

      # loader(page: 0) is what Active Storage's transformer adds to every variant
      def resized_pixels(**)
        image = ImageProcessing::Vips.source(SOURCE).loader(page: 0).resize_to_limit(100, 100, **).call(save: false)
        Digest::SHA256.hexdigest(image.write_to_memory)
      end
    end
  end
end
