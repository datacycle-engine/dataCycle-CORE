# frozen_string_literal: true

module DataCycleCore
  module Filter
    module Common
      # Filters contents by their duplicate candidates: the pairs of thing_duplicates not marked
      # false positive, of which a content may be either side.
      module DuplicateCandidate
        # Restricts to contents with at least one duplicate candidate, or with none.
        # @param value [String, Boolean] 'true' for contents with candidates, anything else for those without
        def duplicate_candidates(value)
          if value.to_s == 'true'
            reflect(with_candidate_among(candidate_pairs))
          else
            reflect(without_candidate_among(candidate_pairs))
          end
        end

        # Restricts to contents with a duplicate candidate of the given method and score range.
        # @param value [Hash] 'method' (a method, a list of them or 'all'), 'min' and 'max' score
        def duplicate_candidate_filter(value)
          return self if value.blank?

          reflect(with_candidate_among(candidate_pairs(value)))
        end

        # Restricts to contents without a duplicate candidate of the given method and score range.
        # @param value [Hash] see #duplicate_candidate_filter
        def not_duplicate_candidate_filter(value)
          return self if value.blank?

          reflect(without_candidate_among(candidate_pairs(value)))
        end

        private

        def candidate_pairs(value = {})
          duplicate_method = value['method']
          min_score = value['min'].presence&.to_f
          max_score = value['max'].presence&.to_f
          min_score, max_score = max_score, min_score if min_score.present? && max_score.present? && min_score > max_score

          # the bounds stay floats: score is a numeric column, and truncating them here silently
          # widened every fractional bound to the next lower integer
          pairs = DataCycleCore::ThingDuplicate.where(false_positive: false)
          pairs = pairs.where(score: min_score..) if min_score.present?
          pairs = pairs.where(score: ..max_score) if max_score.present?
          pairs = pairs.where(method: duplicate_method) if duplicate_method.present? && duplicate_method != 'all'
          pairs
        end

        # IN over both sides of the pairs: Postgres plans it as it planned the EXISTS over the
        # duplicate_candidates view, with the same estimates. Two EXISTS joined by OR would not become
        # a semi join: Bayern's "Duplicates - POI" took 313 instead of 152 ms.
        def with_candidate_among(pairs)
          either_side = Arel::Nodes::UnionAll.new(pairs.select(:thing_id).arel, pairs.select(:thing_duplicate_id).arel)
          @query.where(thing[:id].in(either_side))
        end

        # One NOT EXISTS for each side of the pairs (#53786). Over the duplicate_candidates view, which
        # has no column statistics, Postgres guessed that the exclusion removes half of the contents,
        # where it removes 5 % on Bayern, and planned the other filters of the search for that
        # remainder. They stay two conditions: Postgres makes an anti join of a NOT EXISTS only at the
        # top level, not under NOT (... OR ...), and one NOT EXISTS over `thing_id = things.id OR
        # thing_duplicate_id = things.id` probes both indexes once per content (RLP, 2.5 million
        # contents: 3.3 s instead of 1.3-1.9 s).
        def without_candidate_among(pairs)
          @query
            .where.not(pairs.where(thing_duplicate[:thing_id].eq(thing[:id])).select(1).arel.exists)
            .where.not(pairs.where(thing_duplicate[:thing_duplicate_id].eq(thing[:id])).select(1).arel.exists)
        end
      end
    end
  end
end
