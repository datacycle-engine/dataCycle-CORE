# frozen_string_literal: true

# Up to 16 rectangles that hug a concept polygon: a 4x4 grid over its bounding box, each cell shrunk to
# the part of the polygon inside it. Filter::Common::ConceptArea#geo_within_classification bounds the
# polygon test with them, so the planner estimates from the polygon's shape instead of its whole box
# (Österreich's box also covers the dense south of Bavaria) and need not read the polygon to build the
# query. The edges come from one array, so neighbouring cells share them and the last ends exactly at the
# box: the cells cover the polygon without gaps. A polygon too thin to clip falls back to its envelope.
class AddGeomBoundsToConceptPolygons < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL.squish
      CREATE OR REPLACE FUNCTION public.concept_polygon_bounds(geom geometry)
      RETURNS geometry
      LANGUAGE plpgsql
      IMMUTABLE STRICT PARALLEL SAFE
      SET search_path = public
      AS $$
      DECLARE
        g geometry := ST_Force2D(geom);
        b box2d := Box2D(g);
        xs float8[];
        ys float8[];
      BEGIN
        xs := ARRAY(SELECT ST_XMin(b) + k * (ST_XMax(b) - ST_XMin(b)) / 4 FROM generate_series(0, 3) k) || ST_XMax(b);
        ys := ARRAY(SELECT ST_YMin(b) + k * (ST_YMax(b) - ST_YMin(b)) / 4 FROM generate_series(0, 3) k) || ST_YMax(b);

        RETURN COALESCE(
          (
            SELECT ST_Collect(ST_Envelope(cells.clipped))
            FROM (
              SELECT ST_ClipByBox2D(g, ST_MakeEnvelope(xs[i], ys[j], xs[i + 1], ys[j + 1], ST_SRID(g))) AS clipped
              FROM generate_series(1, 4) i, generate_series(1, 4) j
            ) cells
            WHERE NOT ST_IsEmpty(cells.clipped)
          ),
          ST_Envelope(g)
        );
      END;
      $$;

      ALTER TABLE concept_polygons
        ADD COLUMN IF NOT EXISTS geom_bounds geometry(Geometry, 4326) GENERATED ALWAYS AS (public.concept_polygon_bounds(geom)) STORED;
    SQL
  end

  def down
    execute <<~SQL.squish
      ALTER TABLE concept_polygons DROP COLUMN IF EXISTS geom_bounds;
      DROP FUNCTION IF EXISTS public.concept_polygon_bounds(geometry);
    SQL
  end
end
