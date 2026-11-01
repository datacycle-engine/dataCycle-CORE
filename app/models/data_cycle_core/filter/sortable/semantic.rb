# frozen_string_literal: true

module DataCycleCore
  module Filter
    module Sortable
      # #49844: the sort that orders by distance in an embedding vector space. Mixed into the same
      # query object as the rest of Sortable, so reflect, query_without_order and
      # sanitized_order_string still resolve.
      module Semantic
        # Orders by cosine distance to the source vector, ascending by default: the nearest first.
        #
        # The name is not free: SortParamTransformations#transform_order_hash derives the method
        # from the API key as sort_#{key.underscore_blanks}, and 'similarity.semantic' yields
        # 'similarity_semantic'. The shorter key 'similarity' is taken - Sortable aliases
        # sort_similarity to the fulltext relevance sort.
        #
        # Answers self when there is nothing to order by, like the other sorts, so
        # #apply_order_parameters! moves on to the next one - a fulltext relevance or an explicit
        # `name`.
        #
        # @param ordering [String] 'ASC' (nearest first) or 'DESC'
        # @param value [Hash] the same value shape Common::Embedding#similar_to takes
        # @return [DataCycleCore::Filter::Search]
        def sort_similarity_semantic(ordering = 'ASC', value = {})
          similarity = DataCycleCore::EmbeddingSimilarity.build(value)
          return self unless similarity&.resolvable?

          reflect(
            query_without_order
              .joins(similarity.sort_join_sql)
              .order(
                sanitized_order_string(similarity.sort_order_string, ordering, true),
                thing[:updated_at].desc,
                thing[:id].desc
              )
          )
        end
      end
    end
  end
end
