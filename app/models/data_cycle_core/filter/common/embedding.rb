# frozen_string_literal: true

module DataCycleCore
  module Filter
    module Common
      # #49844: semantic similarity over the embeddings table.
      module Embedding
        # Restricts the result set to the nearest neighbours of a source vector, which is either
        # another content's embedding, a freetext term embedded on the fly, or a raw vector.
        #
        # An IN-subquery rather than a join: the top-k form an HNSW index can answer
        # (EmbeddingSimilarity#nearest_thing_ids_sql), and a condition no sort drops
        # (EmbeddingSimilarity#sort_join_sql).
        #
        # Contents without a vector in that space do not appear in the result at all. Neither does
        # anything else once the source cannot be resolved: a filter that was asked for and cannot
        # be satisfied answers with nothing, never with the unfiltered catalogue. Only a value
        # naming no source at all - or a disabled feature - leaves the query untouched.
        #
        # The filter reads the source content's vector without asking whether the caller may see
        # that content, so its callers refuse a hidden source first
        # (StoredFilterExtensions::SimilaritySources).
        #
        # @param value [Hash] 'thing' | 'query' | 'vector', plus optional 'external_system',
        #   'max_distance', 'min_distance' and 'limit'
        # @return [DataCycleCore::Filter::Search]
        def similar_to(value)
          similarity = DataCycleCore::EmbeddingSimilarity.build(value)
          return self if similarity.nil?
          return none unless similarity.resolvable?

          reflect(@query.where(thing[:id].in(similarity.nearest_thing_ids)))
        end
      end
    end
  end
end
