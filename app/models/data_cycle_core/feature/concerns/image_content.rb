# frozen_string_literal: true

module DataCycleCore
  module Feature
    module Concerns
      # Shared by the pixies that only make sense on an image: the annotation service is a vision
      # service, and neither a focus point nor an alt text has a meaning elsewhere.
      module ImageContent
        IMAGE_ASSET_TYPE = 'image'

        # #image_content? first, ahead of everything Base#allowed? asks: the wand's helper asks this
        # for every string and text attribute of every template, and on a non-image one -- a
        # Veranstaltung with 30 of them -- Base walks the schema for the configuration and again per
        # dependency, for an answer the memoized asset property settles on its own.
        #
        # @param content [DataCycleCore::Thing, nil] content or template thing being edited
        # @return [Boolean] whether the pixie may run for this content
        def allowed?(content = nil)
          (image_content?(content) && super).present?
        end

        # Decided from the template's asset property rather than from a template name list, so a
        # project's own image templates are covered too.
        #
        # Also answered by the module itself (Concerns::ImageContent.image_content?), for a feature
        # that needs this rule without the image-only #allowed? that comes with extending the
        # module - the generic embedding feature asks it to tell an image template, whose
        # representation is the image URL, from one that configures :fields: (#49844).
        #
        # @param content [DataCycleCore::Thing, nil]
        # @return [Boolean]
        def self.image_content?(content)
          asset_key = content.try(:asset_property_names)&.first
          return false if asset_key.blank?

          content.properties_for(asset_key)&.dig('asset_type') == IMAGE_ASSET_TYPE
        end

        # @see .image_content?
        # Fully qualified: the module is extended into the feature classes, so a bare :ImageContent
        # would be resolved in their namespace and raise NameError.
        delegate :image_content?, to: 'DataCycleCore::Feature::Concerns::ImageContent'

        # What a picture is identified by: the checksum of its upload, or the supplier's URL of an
        # imported one - not a rendition URL, which changes with every save of the content. The
        # annotation (ImageAnnotation.picture_digest) and the vector of datacycle-feature-embedding
        # both record a digest of it, so a new upload or a new supplier URL renews both.
        #
        # @param content [DataCycleCore::Thing, nil]
        # @return [String, nil] nil for an image with neither
        def self.picture_source(content)
          asset_key = content.try(:asset_property_names)&.first
          asset = content.try(asset_key) if asset_key.present?

          asset.try(:file).try(:checksum).presence || content.try(:content_url).presence
        end

        # The URL the annotation service is asked to fetch, always derived here and never taken from
        # a request: a client-supplied URL would turn a suggestion endpoint into a fetch proxy.
        #
        # The service is sent a web version, at most 2048 px, rather than the original, which
        # OpenRouter refuses above 10 MB -- a photographer's original is often larger, a 22 MB JPEG
        # or a 40 MB TIFF (#52685). The imgproxy one comes first, as in the computed ALT label
        # (:parameters: [virtual_web_url, content_url] in datacycle-feature-ai_lector), so a wand and
        # a recompute send the same url. The asset's own web version (Image#web_url) stands in where
        # imgproxy is off, and in the upload mask: its content is not saved yet, so it has no stored
        # urls, and imgproxy fetches the file from things/<id>/asset/content.
        #
        # An imported image has no asset: Wikidata's and Canto's (#49225) Bild contents carry the
        # file's url instead, and asking the asset answers nil -- which made both wands fail with
        # "no data" on every imported image.
        #
        # A url without a host is skipped rather than sent -- the service could never fetch it, and
        # the empty answer would be cached for three days. Image#web_url always carries one, so what
        # this still guards is an imported content whose own url property holds a path-relative
        # value (e.g. media/foo.jpg), which a source feed may deliver.
        #
        # @param content [DataCycleCore::Thing]
        # @param asset [DataCycleCore::Asset, nil]
        # @return [String, nil]
        def image_url(content, asset = nil)
          [content.try(:virtual_web_url), asset.try(:web_url), content.try(:content_url)]
            .detect { |url| url.to_s.start_with?('http') }
        end

        # The annotations of an ai_lector answer (Feature['AiLector']#get_image_annotation). A Hash for
        # any answer a pixie can read, so every consumer is spared the type guard.
        #
        # @param result [Object] what the backend answered
        # @return [Hash]
        def annotation_data(result)
          result.is_a?(::Hash) ? result : {}
        end
      end
    end
  end
end
