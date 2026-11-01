# frozen_string_literal: true

module DataCycleCore
  class ConceptPolygon < ApplicationRecord
    belongs_to :concept

    def self.to_bbox
      select_sql = <<~SQL.squish
        json_build_object(
          'xmin', st_xmin(ST_Extent(concept_polygons.geom_simple)),
          'ymin', st_ymin(ST_Extent(concept_polygons.geom_simple)),
          'xmax', st_xmax(ST_Extent(concept_polygons.geom_simple)),
          'ymax', st_ymax(ST_Extent(concept_polygons.geom_simple))
        )
      SQL
      query = reorder(nil).except(:limit, :offset).select(select_sql)

      connection.select_all(query).first&.values&.first
    end

    # The rectangles of geom_bounds (see AddGeomBoundsToConceptPolygons) of the relation's polygons,
    # which together cover each polygon. Unlike to_bbox they come from geom, not geom_simple: a box
    # around the simplified polygon can be narrower than the polygon ST_Intersects tests in
    # Filter::Common::ConceptArea#geo_within_classification.
    #
    # @return [Array<Array<Float>>] one [xmin, ymin, xmax, ymax] per rectangle; polygons without a geometry have none
    def self.bounds
      reorder(nil)
        .joins('CROSS JOIN LATERAL ST_Dump(concept_polygons.geom_bounds) AS bounds')
        .pluck(*['ST_XMin', 'ST_YMin', 'ST_XMax', 'ST_YMax'].map { |function| Arel.sql("#{function}(bounds.geom)") })
    end

    def self.to_mvt(x, y, z, layer_name)
      select_sql = <<~SQL.squish
        concept_polygons.concept_id AS id,
        concept_polygons.geom_simple AS geometry,
        array_to_json(ARRAY ['skos:Concept']::VARCHAR []) AS "@type",
        concept.internal_name AS name
      SQL

      outer_select_sql = <<~SQL.squish
        ST_AsMVTGeom(ST_Transform(t.geometry, 3857), ST_TileEnvelope(#{z}, #{x}, #{y})) AS geom,
        t.id AS "@id",
        t."@type" AS "@type",
        t.name AS name
      SQL

      query = unscoped.with(
        mvtgeom: unscoped
          .select(outer_select_sql)
          .from(
            reselect(select_sql)
          .joins(:concept)
          .where(sanitize_sql(["ST_Intersects(concept_polygons.geom_simple, ST_Transform(ST_TileEnvelope(#{z}, #{x}, #{y}), 4326))"]))
          .arel.as('t')
          )
      )
        .select("ST_AsMVT(mvtgeom, '#{layer_name.presence || 'dcConcepts'}')")
        .from('mvtgeom')

      connection.unescape_bytea(
        connection.select_all(query).first&.values&.first
      )
    end

    def self.combined_geojson
      select_sql = <<~SQL.squish
        ST_AsGeoJSON(ST_Force3D(ST_MakeValid(ST_Union(concept_polygons.geom)))) AS geom
      SQL

      connection.select_all(except(:order).select(select_sql)).first&.values&.first
    end

    def self.upsert_all_geoms(data)
      count = 0
      return count if data.blank?

      data.each_slice(1000) do |group|
        transaction(joinable: false, requires_new: true) do
          connection.exec_query('SET LOCAL statement_timeout = 0;')
          where(concept_id: group.pluck(:concept_id)).delete_all
          inserted = insert_all(group, returning: :id)
          count += inserted.count
        end
      end

      count
    end
  end
end
