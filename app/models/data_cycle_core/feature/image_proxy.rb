# frozen_string_literal: true

require 'openssl'
require 'base64'

module DataCycleCore
  module Feature
    class ImageProxy < Base
      class << self
        SUPPORTED_CONTENT_TYPES = ['Bild', 'ImageObject', 'ImageVariant', 'ImageObjectVariant', 'VideoObject', 'Video', 'PDF'].freeze
        SUPPORTED_FILE_EXTENSIONS = ['jpg', 'jpeg', 'png', 'avif', 'webp', 'gif'].freeze
        # left off the url: imgproxy then keeps an svg source as svg, also for a browser that accepts
        # webp, and sends it sanitized with `Content-Security-Policy: script-src 'none'`. imgproxy would
        # refuse a url signed for svg, as nginx passes only SUPPORTED_FILE_EXTENSIONS on as the format.
        PASSTHROUGH_FILE_EXTENSIONS = ['svg'].freeze

        def mini_thumb_url(content:)
          process_image(
            content:,
            variant: 'dynamic',
            image_processing: {
              'preset' => 'default',
              'resize_type' => 'fill',
              'width' => 50,
              'height' => 50,
              'enlarge' => 0,
              'gravity' => 'sm'
            }
          )
        end

        # The url of one variant of the image a content stands for: a signed imgproxy url under
        # /asset/, or for the original variant the unprocessed source itself.
        #
        # @param content [DataCycleCore::Thing]
        # @param variant [String] a key of the instance's image_proxy config, e.g. default, web, original
        # @param image_processing [Hash] imgproxy options replacing the variant's configured processing
        # @return [String, nil] nil unless the feature is enabled, the content's template is supported,
        #   it has an asset or a content_url, and the instance configures the variant
        def process_image(content:, variant:, image_processing: {})
          return unless processable?(content:, variant:)
          return original_url(content) if variant == 'original'

          image_processing = image_processing.presence || config.dig(variant, 'processing')
          target_url = [
            Rails.application.config.asset_host,
            'asset',
            content.id
          ]

          format = image_file_extension(content, variant, image_processing)
          target_url << imgproxy_signature(content, image_processing, format) if image_processing.is_a?(::Hash) && image_processing.present?

          target_url << content.cache_valid_since.to_i

          if variant == 'dynamic'
            return unless image_processing.is_a?(::Hash) && !image_processing.empty?

            preset = image_processing['preset'] || 'default'
            target_url += [
              preset,
              image_processing['resize_type'],
              image_processing['width'],
              image_processing['height'],
              image_processing['enlarge'],
              image_processing['gravity']
            ]
          else
            target_url << variant
          end

          target_url << image_filename(content, variant, image_processing)
          target_url.join('/')
        end

        def config
          DataCycleCore.features[name.demodulize.underscore.to_sym][:config]
        end

        def frontend_enabled?
          enabled? && DataCycleCore.features[name.demodulize.underscore.to_sym].dig(:frontend, :enabled)
        end

        def supported_content_type?(content)
          SUPPORTED_CONTENT_TYPES.include?(content.template_name)
        end

        private

        def processable?(content:, variant:)
          enabled? && content.is_a?(DataCycleCore::Thing) && supported_content_type?(content) && config.include?(variant) && (content&.asset.present? || content.try(:content_url).present?)
        end

        def image_filename(content, variant, processing)
          name = content.name&.parameterize(separator: '_').presence || content.slug.presence || content.id
          file_extension = image_file_extension(content, variant, processing)
          file_extension.present? ? "#{name}.#{file_extension}" : name
        end

        def image_file_extension(content, variant, processing)
          if processing&.dig('format').present?
            ext_name = processing['format']
          elsif variant == 'default'
            orig_url = content.content_url
            ext_name = orig_url.present? ? File.extname(orig_url)&.split('.')&.last : ''
          end
          return if ext_name.blank? || PASSTHROUGH_FILE_EXTENSIONS.include?(ext_name)
          return 'jpeg' unless SUPPORTED_FILE_EXTENSIONS.include?(ext_name)

          ext_name
        end

        def imgproxy_signature(content, processing, format)
          raise 'Insufficient imgproxy credentials! Validate imgproxy_key and imgproxy_salt secrets!' unless ENV['IMGPROXY_KEY'].present? && ENV['IMGPROXY_SALT'].present?

          key = [ENV['IMGPROXY_KEY']].pack('H*')
          salt = [ENV['IMGPROXY_SALT']].pack('H*')
          url = source_url(content)
          cachebuster = content.cache_valid_since.to_i
          preset = processing['preset'] || 'default'
          resize_type = processing['resize_type']
          width = processing['width']
          height = processing['height']
          gravity = processing['gravity']
          enlarge = processing['enlarge']
          extension = processing['format'] || format

          path = "/cachebuster:#{cachebuster}/preset:#{preset}/resize:#{resize_type}:#{width}:#{height}:#{enlarge}/gravity:#{gravity}/filename:#{content.id}/plain/#{url}@#{extension}"

          digest = OpenSSL::Digest.new('sha256')
          Base64.urlsafe_encode64(OpenSSL::HMAC.digest(digest, key, "#{salt}#{path}")).tr('=', '')
        end

        # The unprocessed source, for a client that crops with an image proxy of its own: cropping from
        # the default variant instead waits for imgproxy to render that at full size first (#52392).
        # Such a proxy caches by url, so the url carries cache_valid_since as of its last compute,
        # which a change of content_url, name or slug triggers.
        #
        # @param content [DataCycleCore::Thing]
        # @return [String] e.g. https://example.com/things/<id>/asset/content?cachebuster=1783801317
        def original_url(content)
          "#{source_url(content)}?cachebuster=#{content.cache_valid_since.to_i}"
        end

        # The url imgproxy fetches every variant's source from. ContentsController#asset redirects it
        # to the content's file: its content_url, for a video or PDF its preview image. Not
        # asset/original, which that action redirects to the thumbnail.
        #
        # @param content [DataCycleCore::Thing]
        # @return [String] e.g. https://example.com/things/<id>/asset/content
        def source_url(content)
          [Addressable::URI.parse(Rails.application.config.asset_host).to_s, 'things', content.id, 'asset', 'content'].join('/')
        end
      end
    end
  end
end
