# frozen_string_literal: true

module DataCycleCore
  module Filter
    module Common
      # Filters on the area of a concept's polygons (concept_polygons), e.g. contents in Tirol.
      module ConceptArea
        SKIP_POLYGON_BOUNDS_KEY = :data_cycle_core_skip_polygon_bounds

        class << self
          # Runs the block with geo_within_classification testing the polygons alone, without the rectangles
          # estimable_by_polygon_bounds reads when the query is built. StoredFilter#sync_sql_representation!
          # persists its SQL as a function that runs long after the save: rectangles read at the save would
          # miss the contents of a polygon that grows or is imported later. The function gives up the estimate
          # for that: the named stored filters on the copy of hub.datacycle.cloud count in up to 0.86 s
          # there instead of 0.4 s. Thread-local, as Filter::Common::Date.without_validity_filters.
          # @return [Object] the return value of the block
          def without_polygon_bounds
            previous = Thread.current[SKIP_POLYGON_BOUNDS_KEY]
            Thread.current[SKIP_POLYGON_BOUNDS_KEY] = true

            yield
          ensure
            Thread.current[SKIP_POLYGON_BOUNDS_KEY] = previous
          end

          # @return [Boolean] whether geo_within_classification currently leaves out the boxes
          def polygon_bounds_disabled?
            Thread.current[SKIP_POLYGON_BOUNDS_KEY].present?
          end
        end

        # @param ids [Array<String>] concept ids; a concept without a polygon matches nothing
        # @return [DataCycleCore::Filter::Search] contents whose primary geometry intersects one of their polygons
        def geo_within_classification(ids)
          return self if ids.blank?

          # The approach of chaining ORs is still the most efficient though not the prettiest
          # Following variants where considered:
          # * ST_Union of all classification-geometries -> does not use an index on the resulting multi-geometry
          # * ST_Intersect on all classification-geometries whith pre-filter on concept_id and a BBOX-filter on geometries (&&) -> inides not optimally used
          contains_queries = []
          ids.each do |id|
            sub_query = DataCycleCore::ConceptPolygon
              .select(:geom)
              .limit(1)
              .where(concept_id: id)
              .arel

            contains_queries << st_intersects(sub_query, geometries_table[:geom_simple])
          end

          reflect(
            @query
              .where(
                DataCycleCore::Geometry.select(1).arel
                .where(
                  geometries_table[:thing_id].eq(thing[:id])
                  .and(geometries_table[:is_primary].eq(true))
                  .and(estimable_by_polygon_bounds(or_all(contains_queries), ids))
                ).exists
              )
          )
        end

        # @param ids [Array<String>] concept ids
        # @return [DataCycleCore::Filter::Search] contents whose primary geometry lies outside one of their polygons
        def not_geo_within_classification(ids)
          return self if ids.blank?

          contains_queries = []
          ids.each do |id|
            sub_query = DataCycleCore::ConceptPolygon
              .select(:geom)
              .limit(1)
              .where(concept_id: id)
              .arel

            contains_queries << st_intersects(sub_query, geometries_table[:geom_simple]).not
          end

          reflect(
            @query
              .where(
                DataCycleCore::Geometry.select(1).arel
                .where(
                  geometries_table[:thing_id].eq(thing[:id])
                  .and(geometries_table[:is_primary].eq(true))
                  .and(or_all(contains_queries))
                ).exists
              )
          )
        end

        private

        # Returns the polygon test of geo_within_classification in a form the planner can estimate.
        # The planner cannot look into the polygon subqueries before it runs them, so PostGIS
        # estimates ST_Intersects against one at its default selectivity: 33 instead of 81,442
        # geometries for Nordrhein-Westfalen on a copy of hub.datacycle.cloud, where an endpoint
        # filtered on it was estimated at one content instead of 442 and the MCP per-tree count
        # rescanned those 442 for each of 9 million collected_concept_contents rows (62 s).
        #
        # The polygons are too large to inline (up to 4 MB there), so the index scan and the estimate
        # run on the constant rectangles of ConceptPolygon.bounds, as for within_box, and COALESCE keeps
        # the exact test out of the estimate; the per-tree count then takes 0.1 s. NULL and FALSE reject
        # a row alike.
        def estimable_by_polygon_bounds(polygon_test, ids)
          return polygon_test if ConceptArea.polygon_bounds_disabled?

          boxes = DataCycleCore::ConceptPolygon.where(concept_id: ids).bounds
          return Arel::Nodes::False.new if boxes.empty?

          or_all(boxes.map { |box| intersects(geometries_table[:geom_simple], st_makeenvelope(*box, 4326)) })
            .and(Arel::Nodes::NamedFunction.new('COALESCE', [polygon_test, Arel::Nodes::False.new]))
        end
      end
    end
  end
end
