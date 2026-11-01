# frozen_string_literal: true

module DataCycleCore
  module Mcp
    # The concept schemes (classification trees) of an endpoint -- one definition for every tool
    # that needs "the facets of this endpoint" (list_facets, resolve_concepts). A second,
    # diverging selection would not be explainable to a client: resolve_concepts would
    # propose concepts from trees list_facets does not name (or conversely withhold some).
    #
    # When facets are configured explicitly on the endpoint (concept_schemes), exactly those apply
    # (a curated selection). Where the curation is missing -- or where there is no endpoint at all,
    # as on the global mount -- the API-visible trees carrying at least one content of the result
    # space are derived instead, from the very per-tree count list_facets reports: one pass over the
    # result space rather than an existence check per tree followed by that count.
    class EndpointFacets
      # The facets' metrics, their per-tree content counts a Mcp::Measurement: list_facets and
      # resolve_concepts each derive the trees of the same result space, ~5 s per pass on
      # Rheinland-Pfalz.
      class Metrics < DataCycleCore::Mcp::ConceptSchemeMetrics
        private

        # The trees' structure changes with a concept import only, yet list_facets measured it with
        # every call: ~110 ms for the 61 trees of a copy of hub.datacycle.cloud.
        def measure_structure
          DataCycleCore::Mcp::Measurement.cached('concept_scheme_structure', *@scheme_ids.sort) { super }
        end

        # Without Memoize, which the planner puts in front of things to probe it once per
        # collected_concept_contents row: on a copy of hub.datacycle.cloud the global scope's 9 million
        # rows took 7.6 s with it and 2.0 s without, one of five endpoints 1.4 s and 0.7 s, and the
        # other four stayed within 5%. Inside an enclosing transaction the SET LOCAL holds until that
        # one ends.
        def count_things(query)
          DataCycleCore::Mcp::Measurement.cached('concept_scheme_thing_counts', query.to_sql) do
            DataCycleCore::CollectedConceptContent.transaction(requires_new: true) do
              DataCycleCore::CollectedConceptContent.connection.exec_query('SET LOCAL enable_memoize = off')
              super
            end
          end
        end
      end

      # @param context [Hash] the server context of a tool (:stored_filter, :base_query);
      #   :stored_filter is absent on the global mount, where the derived branch always applies.
      def initialize(context)
        @stored_filter = context[:stored_filter]
        @base_query = context[:base_query]
      end

      # @return [Array<ConceptScheme>] ordered by name
      def schemes
        @schemes ||= (curated? ? configured : candidates.where(id: metrics.populated_scheme_ids)).order(:name).to_a
      end

      # @return [Metrics] counted once, for the selection and the response alike
      def metrics
        @metrics ||= Metrics.new(scheme_ids: (curated? ? configured : candidates).pluck(:id), base_query: @base_query)
      end

      private

      def curated?
        @stored_filter&.concept_scheme_ids.present?
      end

      def configured
        DataCycleCore::ConceptScheme.where(id: @stored_filter.concept_scheme_ids)
      end

      def candidates
        DataCycleCore::ConceptScheme.where(internal: false).visible('api')
      end
    end
  end
end
