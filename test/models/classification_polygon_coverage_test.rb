# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Coverage for ConceptPolygon's spatial class-methods. The read aggregates
  # (to_bbox/to_mvt/combined_geojson) are executed over the empty table - that still
  # exercises the full SQL construction and the unescape/extract tail - while
  # upsert_all_geoms is driven once with a real geometry to cover the slice/insert loop.
  class ClassificationPolygonCoverageTest < DataCycleCore::TestCases::ActiveSupportTestCase
    test 'to_bbox builds and runs the extent json query' do
      assert_nothing_raised { DataCycleCore::ConceptPolygon.to_bbox }
    end

    test 'bounds cover each polygon with rectangles that leave out what it does not cover' do
      l_shaped, without_polygon = DataCycleCore::Concept.limit(2).pluck(:id)
      DataCycleCore::ConceptPolygon.create!(concept_id: l_shaped, geom: RGeo::Cartesian.factory(srid: 4326).parse_wkt('POLYGON ((0 0, 4 0, 4 1, 1 1, 1 4, 0 4, 0 0))'))

      bounds = DataCycleCore::ConceptPolygon.where(concept_id: [l_shaped, without_polygon]).bounds

      assert_equal [0.0, 0.0, 4.0, 4.0], [bounds.map(&:first).min, bounds.map(&:second).min, bounds.map(&:third).max, bounds.map(&:fourth).max]
      assert(bounds.none? { |xmin, ymin, xmax, ymax| xmin < 3 && xmax > 3 && ymin < 3 && ymax > 3 }, 'expected no rectangle over the empty corner')
    end

    # pg_restore loads concept_polygons under an empty search_path and computes geom_bounds for every row. Rolling
    # back the savepoint ends the SET LOCAL, which would otherwise hold for the rest of the class's transaction.
    test 'geom_bounds is computed under the empty search_path of pg_restore' do
      connection = ActiveRecord::Base.connection
      concept_id = DataCycleCore::Concept.pick(:id)
      rectangles = nil

      ActiveRecord::Base.transaction(requires_new: true) do
        connection.execute("SET LOCAL search_path = ''")
        rectangles = connection.select_value(<<~SQL.squish)
          INSERT INTO public.concept_polygons (concept_id, geom, created_at, updated_at)
          VALUES (#{connection.quote(concept_id)}, public.ST_GeomFromText('POLYGON ((0 0, 4 0, 4 1, 1 1, 1 4, 0 4, 0 0))', 4326), now(), now())
          RETURNING public.ST_NumGeometries(geom_bounds)
        SQL
        raise ActiveRecord::Rollback
      end

      assert_equal 7, rectangles
    end

    test 'to_mvt builds and runs the MVT tile query (named and default layer)' do
      # to_mvt's SELECT references the table by the singular association name; that
      # alias only exists when the caller both joins AND filters via the association
      # hash, exactly as Mvt::V1::ClassificationTreesController#select does.
      relation = DataCycleCore::ConceptPolygon
        .joins(:concept)
        .where(concept: { id: [SecureRandom.uuid] })

      assert_nothing_raised { relation.to_mvt(0, 0, 0, 'dcConcepts') }
      assert_nothing_raised { relation.to_mvt(0, 0, 0, nil) }
    end

    test 'combined_geojson builds and runs the union geojson query' do
      assert_nothing_raised { DataCycleCore::ConceptPolygon.combined_geojson }
    end

    test 'upsert_all_geoms returns 0 for blank data and inserts the slices otherwise' do
      assert_equal 0, DataCycleCore::ConceptPolygon.upsert_all_geoms([])
      assert_equal 0, DataCycleCore::ConceptPolygon.upsert_all_geoms(nil)

      alias_id = DataCycleCore::Concept.first.id
      factory = RGeo::Geographic.spherical_factory(srid: 4326)
      geom = factory.point(11.0, 47.0)

      # geom_simple is a generated column - only geom is inserted.
      count = DataCycleCore::ConceptPolygon.upsert_all_geoms(
        [{ concept_id: alias_id, geom: }]
      )

      assert_equal 1, count
    end
  end
end
