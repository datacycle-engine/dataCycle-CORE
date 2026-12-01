# frozen_string_literal: true

require 'fastimage'
require 'vips'
require 'phash'

module DataCycleCore
  class Image < Asset
    has_one_attached :file
    after_create_commit :set_duplicate_hash

    cattr_reader :versions, default: { original: {}, thumb_preview: {}, web: {}, default: {} }

    WEB_SAVE_MIME_TYPES = [
      'image/gif',
      'image/png',
      'image/jpeg',
      'image/webp'
    ].freeze

    DEFAULT_MIME_TYPE = 'image/jpeg'

    # ActiveStorage's variable_content_types that libvips refuses. #processed_variant serves a variant of
    # them built before, but builds no new one; off that list, file.variant would raise InvariableError.
    #
    # libvips has no loader of its own for them. Before Rails 8.1.3.1 it opened them through magickload,
    # which Rails 8.1.3.1 blocks (Vips.block_untrusted): a new variant would raise "VipsForeignLoad: ...
    # is not a known file format".
    LIBVIPS_REFUSED_CONTENT_TYPES = ['image/bmp', 'image/vnd.adobe.photoshop', 'image/vnd.microsoft.icon'].freeze

    IM_COLORSPACE_MAPPINGS = {
      'srgb' => 'sRGB',
      'cmyk' => 'CMYK',
      'b-w' => 'GRAY'
    }.freeze

    def custom_validators
      DataCycleCore.uploader_validations[self.class.name.demodulize.underscore]&.except(:format)&.presence&.each do |validator, options|
        try("#{validator}_validation", options)
      end
    end

    def self.extension_white_list
      DataCycleCore.uploader_validations.dig(:image, :format).presence || ['jpg', 'jpeg', 'gif', 'png', 'bmp', 'tif', 'tiff', 'webp']
    end

    def self.content_type_white_list
      super.map { |type| type.gsub('application', 'image') }
    end

    def resolution_validation(options)
      return unless file&.attached?
      return if vector_graphic?

      width, height = pixel_size
      resolution = width * height

      if options.key?(:max) && resolution > options[:max].to_i
        errors.add(:file,
                   :invalid,
                   path: 'uploader.validation.resolution.max',
                   substitutions: { data: { method: 'number_with_delimiter', value: options[:max].to_i } })
      elsif options.key?(:min) && resolution < options[:min].to_i
        errors.add(:file,
                   :invalid,
                   path: 'uploader.validation.resolution.min',
                   substitutions: { data: { method: 'number_with_delimiter', value: options[:min].to_i } })
      end
    rescue StandardError
      errors.add(:file, :invalid, path: 'uploader.validation.invalid_file')
    end

    def dimensions_validation(options)
      return if options.dig(:exclude, :format)&.include?(file.filename&.to_s&.split('.')&.last) || file&.attached? == false
      return if vector_graphic?

      width, height = pixel_size

      within_bounds = options.except(:exclude, :landscape, :portrait).presence&.any? do |_, v|
        width <= v.dig(:max, :width).to_i ||
          height <= v.dig(:max, :height).to_i ||
          (v.dig(:min, :width).present? && width >= v.dig(:min, :width).to_i) ||
          (v.dig(:min, :height).present? && height >= v.dig(:min, :height).to_i)
      end
      return if within_bounds

      if width >= height
        if width < options.dig(:landscape, :min, :width).to_i
          errors.add :file,
                     :invalid,
                     path: 'uploader.validation.dimensions.landscape.min.width',
                     substitutions: { data: options.dig(:landscape, :min, :width).to_i }
        end
        if height < options.dig(:landscape, :min, :height).to_i
          errors.add :file,
                     :invalid,
                     path: 'uploader.validation.dimensions.landscape.min.height',
                     substitutions: { data: options.dig(:landscape, :min, :height).to_i }
        end
        if options.dig(:landscape, :max, :width).present? && width > options.dig(:landscape, :max, :width).to_i
          errors.add :file,
                     :invalid,
                     path: 'uploader.validation.dimensions.landscape.max.width',
                     substitutions: { data: options.dig(:landscape, :max, :width).to_i }
        end
        if options.dig(:landscape, :max, :height).present? && height > options.dig(:landscape, :max, :height).to_i
          errors.add :file,
                     :invalid,
                     path: 'uploader.validation.dimensions.landscape.max.height',
                     substitutions: { data: options.dig(:landscape, :max, :height).to_i }
        end
      else
        if width < options.dig(:portrait, :min, :width).to_i
          errors.add :file,
                     :invalid,
                     path: 'uploader.validation.dimensions.portrait.min.width',
                     substitutions: { data: options.dig(:portrait, :min, :width).to_i }
        end
        if height < options.dig(:portrait, :min, :height).to_i
          errors.add :file,
                     :invalid,
                     path: 'uploader.validation.dimensions.portrait.min.height',
                     substitutions: { data: options.dig(:portrait, :min, :height).to_i }
        end
        if options.dig(:portrait, :max, :width).present? && width > options.dig(:portrait, :max, :width).to_i
          errors.add :file,
                     :invalid,
                     path: 'uploader.validation.dimensions.portrait.max.width',
                     substitutions: { data: options.dig(:portrait, :max, :width).to_i }
        end
        if options.dig(:portrait, :max, :height).present? && height > options.dig(:portrait, :max, :height).to_i
          errors.add :file,
                     :invalid,
                     path: 'uploader.validation.dimensions.portrait.max.height',
                     substitutions: { data: options.dig(:portrait, :max, :height).to_i }
        end
      end
    rescue StandardError
      errors.add(:file, :invalid, path: 'uploader.validation.invalid_file')
    end

    def duplicate_candidates
      @duplicate_candidates ||= if duplicate_check&.dig('phash').blank?
                                  []
                                else
                                  DataCycleCore::Image
                                    .joins(thing: [:translations, :thing_template])
                                    .where("thing_templates.schema -> 'features' -> 'duplicate_candidate' ->> 'module' = ?", 'BildPhash')
                                    .where("duplicate_check IS NOT NULL AND duplicate_check ->> 'phash' IS NOT NULL AND duplicate_check ->> 'phash' != '0' AND phash_hamming(?, duplicate_check ->> 'phash') <= ? AND assets.id != ?", duplicate_check['phash']&.to_s, 6, id)
                                    .select('DISTINCT ON ("things"."id") "assets".*')
                                    .flat_map(&:thing)
                                end
    end

    def duplicate_candidates_with_score
      @duplicate_candidates_with_score ||= if duplicate_check&.dig('phash').blank?
                                             []
                                           else
                                             DataCycleCore::Image
                                               .joins(thing: [:thing_template])
                                               .select("(100 - (100 * phash_hamming('#{duplicate_check['phash']}', assets.duplicate_check ->> 'phash') / 255)) AS score, asset_contents.thing_id AS thing_id")
                                               .where("thing_templates.schema -> 'features' -> 'duplicate_candidate' ->> 'module' = ?", 'BildPhash')
                                               .where("assets.duplicate_check IS NOT NULL AND assets.duplicate_check ->> 'phash' IS NOT NULL AND assets.duplicate_check ->> 'phash' != '0' AND phash_hamming(?, assets.duplicate_check ->> 'phash') <= ? AND assets.id != ?", duplicate_check['phash']&.to_s, 6, id)
                                               .map { |d| { thing_duplicate_id: d.thing_id, method: 'bild_phash', score: d.score } }
                                           end
    end

    def thumb_preview(transformation = {})
      processed_variant('thumb_preview') do
        file.variant(resize_to_fit: [300, 300], colourspace: 'srgb', format: format_for_transformation(transformation['format']))
      end
    end

    # Absolute URL of the web version (#web), which the web_url property of an image template stores
    # (Utility::Compute::Image.web_url). The version is generated on the first call.
    #
    # @return [String, nil] nil without a file, for one ActiveStorage cannot vary (an svg), for a bmp
    #   without a web version built before (LIBVIPS_REFUSED_CONTENT_TYPES), or where generating it fails
    def web_url
      DataCycleCore::ActiveStorageService.with_current_options { web&.url }
    end

    def web(transformation = {})
      processed_variant('web') do
        file.variant(resize_to_limit: [2048, 2048], format: format_for_transformation(transformation['format']))
      end
    end

    def default(transformation = {})
      processed_variant('default') do
        file.variant(format: format_for_transformation(transformation['format']))
      end
    end

    def dynamic(transformation = {})
      processed_variant('dynamic') do
        if transformation['width'].present? || transformation['height'].present?
          file.variant(resize_to_fit: [transformation['width']&.to_i || nil, transformation['height']&.to_i || nil], format: format_for_transformation(transformation['format']))
        else
          file.variant(format: format_for_transformation(transformation['format']))
        end
      end
    end

    private

    # The block builds the variant behind the versionable? guard and inside the rescue: an image without
    # a file never reaches format_for_transformation, and `dynamic(nil)` is reported as a failed version.
    def processed_variant(version)
      return unless versionable?

      variant = yield
      return variant.processed unless LIBVIPS_REFUSED_CONTENT_TYPES.include?(file.content_type)

      variant if variant.image.present?
    rescue StandardError => e
      ActiveSupport::Notifications.instrument 'asset_version_generation_failed.datacycle', {
        exception: e,
        asset: self,
        version:
      }
      nil
    end

    # ActiveStorage varies no svg (image/svg+xml is not among its variable_content_types), and the
    # InvariableError of file.variant would be reported as a failed version on every upload.
    def versionable?
      file&.attached? && file.variable?
    end

    # An svg scales to any size without losing detail, so the resolution and dimensions bounds of
    # uploader_validations say nothing about where it can be shown. asset_validator.js skips it as well.
    def vector_graphic?
      file.content_type == 'image/svg+xml'
    end

    def format_for_transformation(format = nil)
      return MiniMime.lookup_by_extension(format)&.extension if format.present? && WEB_SAVE_MIME_TYPES.include?(MiniMime.lookup_by_extension(format)&.content_type)
      return MiniMime.lookup_by_content_type(content_type)&.extension if WEB_SAVE_MIME_TYPES.include?(MiniMime.lookup_by_content_type(content_type)&.content_type)

      MiniMime.lookup_by_content_type(DEFAULT_MIME_TYPE)&.extension
    end

    # Reads the size with FastImage from the file header, as libvips refuses a bmp (see #color_space).
    # FastImage reports a JPEG or TIFF turned by its EXIF orientation as displayed, e.g. a photo stored
    # as 4000x3000 with Orientation 6 as 3000x4000, as do the browser check in asset_validator.js and
    # Utility::Compute::Image.width.
    def pixel_size
      attachable = attachment_changes['file']&.attachable
      upload = attachable.is_a?(::Hash) ? attachable[:io] : attachable

      FastImage.size(upload || file.service.path_for(file.key), raise_on_failure: true)
    end

    def metadata_from_blob
      tempfile = if attachment_changes['file'].attachable.is_a?(::Hash) && attachment_changes['file'].attachable[:io].present?
                   # import from local disc
                   attachment_changes['file'].attachable[:io]
                 else
                   attachment_changes['file'].attachable
                 end

      image_path = tempfile.is_a?(::StringIO) ? tempfile.try(:base_uri) : tempfile.path

      raise ActiveStorage::FileNotFoundError, 'Image path not found' if image_path.nil?

      exif_data = MiniExiftool.new(tempfile, { replace_invalid_chars: 'true' })
      exif_data = exif_data
        .to_hash
        .transform_values { |value| value.is_a?(String) ? value.delete("\u0000") : value }
      exif_data['ImColorSpace'] = color_space(image_path)

      exif_data
    rescue StandardError
      {}
    ensure
      tempfile.try(:rewind)
    end

    # Since Rails 8.1.3.1, ActiveStorage blocks libvips's untrusted loaders, so libvips refuses a bmp or an
    # svg. ExifTool still reads both, and such a file keeps its metadata without a color space.
    def color_space(image_path)
      IM_COLORSPACE_MAPPINGS[Vips::Image.new_from_file(image_path).interpretation.to_s.strip]
    rescue Vips::Error
      nil
    end

    def set_duplicate_hash
      return if duplicate_check&.dig('phash').present? && duplicate_check&.dig('phash')&.positive?

      key = thumb_preview({ 'format' => 'jpeg' })&.key

      return if key.blank?

      update_column(:duplicate_check, { phash: Phash::Image.new(file.service.path_for(key)).try(:fingerprint) })
    end
  end
end
