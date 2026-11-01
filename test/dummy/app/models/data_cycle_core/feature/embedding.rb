# frozen_string_literal: true

module DataCycleCore
  module Feature
    # Test stand-in for the embedding backend feature (plugin gem datacycle-feature-embedding), which
    # is not loaded in data-cycle-core's standalone test environment. See ContentClassifier for why
    # the stand-in has to be a boot-time constant rather than a definition inside a test file.
    #
    # Only the surface core calls is declared: .annotate and .stored_annotation for the pixies'
    # suggestion endpoints, .embed_text, .external_source and .image_external_source for the
    # similarity filter and the imageFinderPixie. Each answers an empty annotation or nil rather
    # than reaching for a network, so an unstubbed call stays harmless; a test stubs what its case
    # needs.
    class Embedding < Base
      class << self
        # @param image_url [String, nil] publicly reachable image URL
        # @return [Hash, nil] normalized annotation payload, shaped like the real feature's
        def annotate(image_url: nil, **)
          return if image_url.blank?

          { 'embedding' => [], 'dimensions' => 0, 'data' => {} }
        end

        # The freetext half of the provider interface, which EmbeddingSimilarity asks for
        # filter[similarTo][query] (#49844). Declared here because Minitest#stub replaces an
        # existing method and cannot add one, and answering nil keeps an unstubbed call from
        # reaching a network -- the filter then treats the term as unembeddable and leaves the
        # query alone.
        #
        # @param text [String]
        # @param external_system [DataCycleCore::ExternalSystem, nil] the vector space the caller
        #   named, which decides the model in the real feature
        # @return [Hash, nil] { 'embedding' => Array<Float>, 'dimensions' => Integer }
        def embed_text(text:, external_system: nil, **) # rubocop:disable Lint/UnusedMethodArgument
          nil
        end

        # The vector space a content's vectors are written to and compared in (#49844): the text
        # space, or the image space for an image. EmbeddingSimilarity reads a source content's
        # vector from it. No space is configured here, so a test names one by stubbing this.
        #
        # @param _content [DataCycleCore::Thing, nil]
        # @return [DataCycleCore::ExternalSystem, nil]
        def external_source(_content = nil)
          nil
        end

        # The space of image vectors (#47880), which the dashboard filters "Ähnlich zu" and
        # "Bilder zu" compare in.
        #
        # @return [DataCycleCore::ExternalSystem, nil]
        def image_external_source
          nil
        end

        # The annotation kept on a content's embedding row, which the suggestion endpoints read
        # before asking the service. Nothing is stored in this environment, so the default answer
        # is none and a test that needs one stubs this.
        #
        # @return [Hash, nil]
        def stored_annotation(_content)
          nil
        end
      end
    end
  end
end
