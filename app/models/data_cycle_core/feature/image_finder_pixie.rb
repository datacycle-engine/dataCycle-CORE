# frozen_string_literal: true

module DataCycleCore
  module Feature
    # #47880: the imageFinderPixie. "Ähnliche Bilder" under an image's detail view and the dashboard
    # filters "Ähnlich zu" (an image) and "Bilder zu" (a search term) read from the image space of the
    # embedding feature (#49844): the contents the viewer may see, ordered by cosine distance - the
    # similarity filter Filter::Common::Embedding#similar_to, run through a StoredFilter so the
    # viewer's backend user filters apply exactly as they do to the dashboard itself.
    #
    #   :image_finder_pixie:
    #     :enabled: true
    #     :allowed: true
    #     :dependencies: [embedding]
    #     :similar_count: 5             # images under the detail view
    #
    # Where a duplicate ends, where "similar" stops and how far a search term reaches are the image
    # space's own (default_options duplicate_max_distance / similar_max_distance /
    # query_max_distance, see EmbeddingSimilarity), so they move with the space when it switches to
    # another model. "Ähnliche Bilder" shows the first few, and its
    # "Weitere Ergebnisse" opens the dashboard on all of them with the filter "Ähnlich zu"
    # (StoredFilterExtensions::SimilaritySources).
    class ImageFinderPixie < Base
      DEFAULT_SIMILAR_COUNT = 5
      MAX_COUNT = 50

      class << self
        include DataCycleCore::Feature::Concerns::ImageContent

        # @return [Module] the frame actions, mixed into ContentsController at boot
        def controller_module
          DataCycleCore::Feature::ControllerFunctions::ImageFinderPixie
        end

        # @return [Module] the frame routes, drawn at boot
        def routes_module
          DataCycleCore::Feature::Routes::ImageFinderPixie
        end

        # @return [Integer] how many similar images the detail view shows
        def similar_count
          (Integer(configuration[:similar_count], exception: false) || DEFAULT_SIMILAR_COUNT).clamp(1, MAX_COUNT)
        end

        # The images most like +content+ that +user+ may see: above the space's duplicate bound,
        # within its similarity bound, nearest first - loaded with what their tiles read, as the
        # dashboard loads its own (Filter::Search#content_includes).
        #
        # @param content [DataCycleCore::Thing] the image whose detail view asks
        # @param user [DataCycleCore::User]
        # @return [Array<DataCycleCore::Thing>] the first #similar_count of them
        def similar_images(content, user)
          similar_to = similar_to_value(content)
          return [] if similar_to.nil?

          nearest(similar_to, user:)&.apply&.content_includes&.limit(similar_count).to_a
        end

        # @param content [DataCycleCore::Thing]
        # @param user [DataCycleCore::User]
        # @return [Integer] how many similar images +user+ may see - what "Weitere Ergebnisse" lists
        def similar_images_total(content, user)
          similar_to = similar_to_value(content)
          return 0 if similar_to.nil?

          nearest(similar_to, user:)&.things(skip_ordering: true)&.count.to_i
        end

        # "Weitere Ergebnisse" of "Ähnliche Bilder": the dashboard with its "Ähnlich zu" filter for the
        # same image (application/filters/_similar_to), which the search carries and saves like any
        # other. In every language, as the block lists them (#nearest).
        #
        # @param content [DataCycleCore::Thing]
        # @return [Hash, nil] dashboard params; nil without an image space
        def similar_images_dashboard_params(content)
          similar_to = similar_to_value(content)
          return if similar_to.nil?

          type = DataCycleCore::StoredFilterExtensions::SimilaritySources::FILTER_TYPE
          { f: { '0' => { 'c' => 'a', 'n' => type, 't' => type, 'v' => similar_to } }, language: ['all'], mode: 'grid' }
        end

        # How near each of +contents+ lies to +content+, for the score under its tile. The same
        # neighbours #similar_images chose from, so a listed image is always among them.
        #
        # @param content [DataCycleCore::Thing] the image whose detail view asks
        # @param contents [Array<DataCycleCore::Thing>] its similar images
        # @return [Hash{String => Float}] cosine distance by content id
        def distances_to(content, contents)
          similar_to = similar_to_value(content)
          return {} if similar_to.nil? || contents.blank?

          DataCycleCore::EmbeddingSimilarity.new(similar_to).neighbour_distances.to_h.slice(*contents.map(&:id))
        end

        # The similarity of "Ähnliche Bilder" without its image: the image space, above its duplicate
        # bound and within its similarity bound. A new "Ähnlich zu" row of the dashboard carries the
        # same (ImageFinderPixieHelper#similarity_filter_bounds), so it lists what "Weitere
        # Ergebnisse" lists.
        #
        # @param space [DataCycleCore::ExternalSystem, nil] the image space of :embedding: by default
        # @return [Hash, nil] the space and its bounds; nil without a space
        def similar_to_bounds(space = embedding_feature.try(:image_external_source))
          return if space.blank?

          {
            'external_system' => space.id,
            'min_distance' => DataCycleCore::EmbeddingSimilarity.duplicate_max_distance(space),
            'max_distance' => DataCycleCore::EmbeddingSimilarity.similar_max_distance(space)
          }.compact
        end

        # The similarity of the dashboard filter "Bilder zu" without its term: the image space, within
        # its bound for a term. A term lies further from every image than an image from a similar one,
        # so the bounds of "Ähnliche Bilder" do not fit it (EmbeddingSimilarity.query_max_distance).
        #
        # @param space [DataCycleCore::ExternalSystem, nil] the image space of :embedding: by default
        # @return [Hash, nil] the space and its bound; nil without a space
        def query_bounds(space = embedding_feature.try(:image_external_source))
          return if space.blank?

          { 'external_system' => space.id, 'max_distance' => DataCycleCore::EmbeddingSimilarity.query_max_distance(space) }.compact
        end

        # @return [Array<String>] the templates whose contents take part: those whose asset is an
        #   image (Concerns::ImageContent.image_content?)
        def image_template_names
          DataCycleCore::ThingTemplate.all.select { |template| image_content?(template.template_thing) }.map(&:template_name)
        end

        private

        def embedding_feature
          DataCycleCore::Feature['Embedding']
        end

        # @return [Hash, nil] the similarity filter of "Ähnliche Bilder" (#similar_to_bounds) for
        #   +content+, in its space; nil without one
        def similar_to_value(content)
          bounds = similar_to_bounds(embedding_feature.try(:external_source, content))

          { 'thing' => content.id }.merge(bounds) if bounds
        end

        # In every language: what makes two images alike is their picture.
        #
        # @return [DataCycleCore::StoredFilter, nil] the search for the contents +user+ may see under
        #   +similar_to+, nearest first; nil where the user filters dropped the similarity - an image
        #   outside them - which would otherwise list everything they see
        def nearest(similar_to, user:)
          filter = DataCycleCore::StoredFilter.new(parameters: [{ 't' => 'similar_to', 'v' => similar_to }], language: ['all'])
          filter.apply_user_filter(user, { scope: 'backend' })
          return unless filter.parameters.any? { |parameter| parameter['t'] == 'similar_to' && parameter['v'] == similar_to }

          filter.apply_sorting_from_parameters(filters: filter.parameters, sort_params: nil)
          filter
        end
      end
    end
  end
end
