# frozen_string_literal: true

require 'image_processing/vips'

raise 'ImageProcessing::Vips::Processor#thumbnail no longer takes sharpen:, check patch!' unless ImageProcessing::Vips::Processor.instance_method(:thumbnail).parameters.include?([:key, :sharpen])

module DataCycleCore
  # Sharpens the result of every resize_* operation with image_processing's mild default mask, unless
  # the caller passes `sharpen: false`.
  #
  # image_processing 1.x sharpened by default and 2.0 stopped. Variants built before 2.0 keep their
  # variation key and are never rebuilt, so new ones would come out softer than those next to them;
  # passing `sharpen: true` per variant instead would change every key and rebuild them all.
  module ImageProcessingSharpenExtension
    private

    def thumbnail(width, height, sharpen: true, **)
      super
    end
  end
end

ImageProcessing::Vips::Processor.prepend(DataCycleCore::ImageProcessingSharpenExtension)
