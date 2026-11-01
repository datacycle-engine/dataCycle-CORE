# frozen_string_literal: true

module DataCycleCore
  module ApiService
    # The applier of +filter[similarTo]+ (#49844), next to FilterApplication rather than inside it:
    # the semantic filter brings its own authorization check, and FilterApplication is already at
    # the size this codebase extracts at. Mixed into ApiService like FilterApplication, so
    # #apply_filters reaches it under the same apply_<key>_filters name.
    module SimilarToFilterApplication
      # Restricts the result set to the semantic neighbourhood of a content or of a freetext term,
      # delegating to Filter::Common::Embedding#similar_to.
      #
      # The values are read back through the schema the request was validated against rather than
      # coerced a second time by hand, so maxDistance arrives as a float the way duplicateCandidates'
      # score bounds do. The camelCase keys go on as they are (EmbeddingSimilarity.normalized_value).
      #
      # @param filters [Hash] :thing, :query, :externalSystem, :maxDistance
      def apply_similar_to_filters(query, filters)
        return query unless query.respond_to?(:similar_to)

        filters = DataCycleCore::MasterData::Contracts::BaseContract::SIMILAR_TO_FILTER.call(filters).to_h
        return query.none unless similar_to_source_visible?(filters[:thing])

        query.similar_to(filters)
      end

      # SECURITY (#49844): the caller names the source content, so it has to be one they may see.
      # Example: an Artikel announcing a new gondola, valid from 1 December, is hidden from the API
      # until then by core's user filter valid_contents - GET /things/:id answers 404. Accepted as
      # a source, filter[similarTo][thing]=<its id> would list the visible contents nearest to it -
      # the lifts and the ski area it is about - and narrowing maxDistance would measure how near
      # each one is; even an empty answer would confirm that the id exists and has a vector.
      # Refused, the filter answers no contents, just as GET /things/:id answers 404.
      #
      # Checked against the caller's api scope (ApiBaseController#api_scope_query, the rule
      # authorize_api_content! enforces for GET /things/:id), not against the query being built:
      # the filters are chained in request order, so the query may already be narrowed to a
      # category or a language the source itself is not in - which is the ordinary "contents like X,
      # but only in category Y", and a cross-lingual "Italian contents like this German one".
      #
      # @param thing_id [String, nil] nil when the source is a term or a raw vector, which name no
      #   content and need no check
      # @return [Boolean]
      def similar_to_source_visible?(thing_id)
        return true if thing_id.blank?
        return true unless respond_to?(:api_scope_query, true)

        scope = api_scope_query
        scope.nil? || scope.exists?(id: thing_id)
      end
    end
  end
end
