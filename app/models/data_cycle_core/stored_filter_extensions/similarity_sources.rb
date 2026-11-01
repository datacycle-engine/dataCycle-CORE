# frozen_string_literal: true

module DataCycleCore
  module StoredFilterExtensions
    # The similar_to filter outside the API (#47880): "Weitere Ergebnisse" of the imageFinderPixie's
    # "Ähnliche Bilder" opens a dashboard search for the images most like an image ("Ähnlich zu"),
    # and "Bilder zu" lists the images nearest to a search term; both ride along like any other
    # filter and can be saved with the search.
    #
    # Filter::Common::Embedding#similar_to - and the semantic sort, which carries the same source -
    # reads the vector of the content it names without asking whether the caller may see that
    # content. Applied for a viewer who may not, it would let them measure that content's distance to
    # everything they see. So a similarity source has to be a content the viewer may open and that
    # their user filters let through, under the scope the search runs in; any other source is
    # refused: the filter finds nothing, as the API answers such a source
    # (ApiService#apply_similar_to_filters), and its sort goes. Checked
    #
    # - for a request's filters as they arrive (FilterConcern#dashboard_request_filters), which keep
    #   only their source, space and bounds - and one search term (#similarity_request_filters);
    # - for every search when the viewer's user filters are applied (FilterParamsHashParser#
    #   apply_user_filter): a saved search opened by id, the imageFinderPixie's "Ähnliche Bilder", an
    #   API endpoint built from a saved search;
    # - inside a union's branches, and for a filter written without its type (`{ similar_to: ... }`),
    #   read the way the query will read it (Type::StoredFilter::Parameters, EmbeddingSimilarity.
    #   normalized_value);
    # - and a definition from a request or a template (#parameters_from_hash) may not name one at all.
    #
    # A saved search taken in by reference (filter_ids, union_filter_ids) runs as its owner saved it.
    module SimilaritySources
      extend ActiveSupport::Concern

      FILTER_TYPE = 'similar_to'
      SORT_METHOD = 'similarity_semantic'
      # What a request may give a similar_to filter: its source - a content or a search term - the
      # vector space and the distance bounds. A raw vector and the neighbour limit stay the server's.
      # A term costs a provider request per distinct term (EmbeddingSimilarity::SourceResolution::
      # QUERY_MAX_LENGTH), so a request gives one, in the image space (#similarity_request_filters).
      SIMILAR_TO_REQUEST_KEYS = ['thing', 'query', 'external_system', 'min_distance', 'max_distance'].freeze
      # What a refused source is replaced by: the nil UUID names no content, so the filter finds
      # nothing (EmbeddingSimilarity::SourceResolution#resolve_thing_source) - and a source that does
      # not exist is answered the same way, so the two cannot be told apart.
      REFUSED_SOURCE = { 'thing' => '00000000-0000-0000-0000-000000000000' }.freeze

      class_methods do
        # @param filters [Array<Hash>] filter parameters
        # @param in_branch [Boolean] whether +filters+ are a union's branch
        # @yieldparam filter [Hash] a similar_to filter as the query reads it, at the top or in a
        #   union's branch
        # @yieldparam in_branch [Boolean] whether it sits in a union's branch
        # @yieldreturn [Hash, nil] the filter to put in its place, nil to drop it
        # @return [Array<Hash>] +filters+ with every similar_to filter replaced by the block's answer;
        #   everything else - and every union branch the block left alone - as it was
        def map_similarity_filters(filters, in_branch: false, &)
          Array.wrap(filters).each_with_object([]) do |element, mapped|
            filter = normalized_parameter(element)

            case filter.try(:[], 't').to_s
            when FILTER_TYPE
              answer = yield(filter, in_branch)
              mapped << answer unless answer.nil?
            when 'union'
              union = map_union(element, filter, &)
              mapped << union unless union.nil?
            else
              mapped << element
            end
          end
        end

        # A request gives one search term, at the top of its search, where the "Bilder zu" row puts it:
        # each distinct term costs a provider request, which the request waits for. A further term is
        # dropped, and so is one in a union's branch, which no row builds - a union of twenty
        # branches with a term each would otherwise cost twenty requests.
        #
        # @param filters [Array<Hash>] the filters of one request
        # @param user [DataCycleCore::User]
        # @return [Array<Hash>] +filters+ with each similar_to filter as a request may give it
        #   (#similarity_request_filter)
        def similarity_request_filters(filters, user)
          term_given = false

          map_similarity_filters(filters) do |filter, in_branch|
            answer = similarity_request_filter(filter, user, term: !in_branch && !term_given)
            term_given ||= answer&.dig('v', 'query').present?
            answer
          end
        end

        # @param filter [Hash] a similar_to filter as the query reads it
        # @param user [DataCycleCore::User]
        # @param term [Boolean] whether it may give a search term (#similarity_request_filters)
        # @return [Hash, nil] the filter as a request may hand it in: a content, refused for one +user+
        #   may not see, or a search term, in the image space of "Bilder zu" (#request_term_space); nil
        #   for anything else - which leaves it no similarity filter
        def similarity_request_filter(filter, user, term:)
          value = DataCycleCore::EmbeddingSimilarity.normalized_value(filter['v']).to_h.slice(*SIMILAR_TO_REQUEST_KEYS)
          return unless names_similarity_source?(value)
          return filter.merge('v' => similarity_source_visible?(value, user) ? value.except('query') : REFUSED_SOURCE.dup) if value['thing'].present?

          space = request_term_space if term
          filter.merge('v' => value.merge('external_system' => space)) if space
        end

        # @param value [Hash, nil] a similar_to filter value
        # @return [Boolean] whether it names a source a request may give - a single content, or a
        #   search term; a submitted filter naming neither narrows nothing (StoredFilter.narrows_nothing?)
        def names_similarity_source?(value)
          thing_id, query = DataCycleCore::EmbeddingSimilarity.normalized_value(value).to_h.values_at('thing', 'query')

          (thing_id.is_a?(::String) && thing_id.uuid?) || (query.is_a?(::String) && query.strip.present?)
        end

        # @param value [Hash] a similar_to filter value
        # @param user [DataCycleCore::User]
        # @param options [Hash, nil] the scope of the user filters, as #apply_user_filter takes it
        # @param filter_reset [Boolean]
        # @return [Boolean] whether +user+ may see the content it names; true for a search term or a
        #   vector, which name none
        def similarity_source_visible?(value, user, options = nil, filter_reset: false)
          thing_id = DataCycleCore::EmbeddingSimilarity.normalized_value(value)&.[]('thing')
          return true if thing_id.blank?
          return false if user.nil? || !thing_id.is_a?(::String) || !thing_id.uuid?

          thing = DataCycleCore::Thing.find_by(id: thing_id)
          return false if thing.nil? || !user.can?(:show, thing)

          new(language: ['all']).apply_user_filter(user, options, filter_reset).things.exists?(id: thing.id)
        end

        # The object browser takes its sort from the request, value included, and applies it after
        # the user filters: a semantic sort there could order by any content (#47880).
        #
        # @param sort_params [Array<Hash>]
        # @return [Array<Hash>] without semantic sorts
        def without_similarity_sorts(sort_params)
          Array.wrap(sort_params).reject { |sort| sort.try(:[], 'm').to_s == SORT_METHOD }
        end

        private

        # The space a request's search term is compared in: the image space of the imageFinderPixie's
        # "Bilder zu", while the feature offers it. Named by the request, the text space would give the
        # dashboard a semantic search it does not offer.
        #
        # @return [String, nil] the space's id; nil while there is no "Bilder zu"
        def request_term_space
          DataCycleCore::Feature::ImageFinderPixie.query_bounds&.[]('external_system') if DataCycleCore::Feature::ImageFinderPixie.enabled?
        end

        # A filter as the query will read it: Type::StoredFilter::Parameters casts every parameter -
        # and apply_union_filter! every union branch - through param_from_definition, which turns
        # `{ 'similar_to' => {...} }` into a similar_to filter.
        def normalized_parameter(element)
          return unless element.is_a?(::Hash) || element.is_a?(::Array)

          DataCycleCore::Type::StoredFilter::Parameters.param_from_definition(element)
        rescue StandardError
          nil
        end

        def map_union(element, filter, &)
          original = DataCycleCore::Type::StoredFilter::Parameters.union_branches(filter['v'])
          branches = original.map { |branch| map_branch(branch, &) }
          # untouched, a saved search keeps its parameters as they are - and its query cache
          return element if branches == original

          kept = branches.compact
          filter.merge('v' => kept) if kept.present?
        end

        # @return [Hash, Array, nil] the branch as it was where the block changed nothing in it, nil
        #   where the block dropped all of it
        def map_branch(branch, &)
          mapped = map_similarity_filters(branch, in_branch: true, &)
          return branch if mapped == Array.wrap(branch)
          return if mapped.empty?

          branch.is_a?(::Array) ? mapped : mapped.first
        end
      end

      # Refuses the similar_to filters - at the top or in a union's branch - whose source +user+ may
      # not see under +options+, and drops their semantic sorts; a filter it keeps runs on the value
      # it checked. Called by #apply_user_filter, with its arguments.
      #
      # @param user [DataCycleCore::User]
      # @param options [Hash, nil]
      # @param filter_reset [Boolean]
      # @return [self]
      def refuse_hidden_similarity_sources!(user, options = nil, filter_reset: false)
        verdicts = {}
        visible = lambda do |value|
          normalized = DataCycleCore::EmbeddingSimilarity.normalized_value(value)
          verdicts.fetch(normalized&.[]('thing')) { |id| verdicts[id] = self.class.similarity_source_visible?(normalized, user, options, filter_reset:) }
        end

        mapped = self.class.map_similarity_filters(parameters) do |filter|
          next filter.merge('v' => REFUSED_SOURCE.dup) unless visible.call(filter['v'])

          normalized = DataCycleCore::EmbeddingSimilarity.normalized_value(filter['v'])
          normalized == filter['v'] ? filter : filter.merge('v' => normalized)
        end
        self.parameters = mapped if mapped != Array.wrap(parameters)

        sorts = Array.wrap(sort_parameters).reject { |sort| sort.try(:[], 'm') == SORT_METHOD && !visible.call(sort['v']) }
        self.sort_parameters = sorts if sorts.size != Array.wrap(sort_parameters).size

        self
      end
    end
  end
end
