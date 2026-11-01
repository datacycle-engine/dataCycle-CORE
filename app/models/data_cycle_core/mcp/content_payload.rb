# frozen_string_literal: true

module DataCycleCore
  module Mcp
    # The get_content payload: the content as Api::V4::ContentsController#show renders it for the
    # same user under the same endpoint, with every geometry but a point summarized.
    #
    # The APIv4 rather than Thing#to_h, so a tool shows what the REST API shows: no attribute the API
    # leaves out (internal keys, disabled attributes), only the endpoint's concept trees, and the
    # linked contents through the user's api_linked filter.
    #
    # Summarized, because a tool result lands in a model's context in one piece: the WKT of a
    # ten-stage tour's line runs to 724 kB, a model reads coordinates at about one token per
    # character, and three such tours exceeded Gemini's context of 1,048,576 tokens.
    # elevation_profile serves the line thinned (Mcp::SeriesPayload), download serves it in full.
    class ContentPayload
      # @param content [DataCycleCore::Thing] a content from the mount's result space
      # @param user [DataCycleCore::User] the caller, whose api_linked user filters apply
      # @param stored_filter [DataCycleCore::StoredFilter, nil] the endpoint of the mount, nil on the
      #   global mount
      def initialize(content, user:, stored_filter: nil)
        @content = content
        @user = user
        @stored_filter = stored_filter
      end

      # @return [Hash] the content's APIv4 node, without the document's @context
      def to_h
        summarized[:node]
      end

      # nil when no geometry was summarized -- Tools::Base#add_warning discards it then.
      def warning
        paths = summarized[:paths]
        return if paths.empty?

        DataCycleCore::Mcp::Translations.t('warnings.summarized_geometry', paths: paths.uniq.join(', '))
      end

      private

      def summarized
        @summarized ||= begin
          paths = []
          node = summarize(JSON.parse(rendered_json)['@graph'].first, [], paths)

          { node:, paths: }
        end
      end

      # The language of the mount when the content has it, otherwise its first translation: the
      # APIv4 renders a content without a translation in the requested language as @id and @type
      # alone.
      def rendered_json
        DataCycleCore::ApiRenderer::ThingRendererV4.new(
          content: @content,
          language: [(@content.first_available_locale || I18n.locale).to_s],
          linked_stored_filter: DataCycleCore::StoredFilter.linked_filter_for_api(user: @user, collection: @stored_filter, content_id: @content.id),
          # The endpoint's trees, as FilterConcern#build_search_query hands them to the REST render.
          classification_trees_parameters: Array.wrap(@stored_filter&.concept_scheme_ids)
        ).render(:json)
      end

      # Every geometry but a point (MasterData::DataConverter.long_geometry); a text that only looks
      # like WKT, a title "POLYGON (Live)", stays as it is.
      #
      # @param paths [Array<String>] collects the dotted key path of every summarized geometry
      def summarize(value, path, paths)
        case value
        when ::Hash then value.to_h { |key, item| [key, summarize(item, [*path, key], paths)] }
        when ::Array then value.map { |item| summarize(item, path, paths) }
        else
          geometry = DataCycleCore::MasterData::DataConverter.long_geometry(value)
          geometry ? summarize_geometry(geometry, path, paths) : value
        end
      end

      def summarize_geometry(geometry, path, paths)
        paths << path.join('.')
        points = points_of(geometry)
        summary = { 'type' => geometry.geometry_type.type_name, 'point_count' => points.size, 'bounding_box' => bounding_box(points) }

        if line?(geometry)
          summary['start'] = coordinates(points.first)
          summary['end'] = coordinates(points.last)
        end

        summary.compact
      end

      def points_of(geometry)
        case geometry
        when RGeo::Feature::Point then [geometry]
        when RGeo::Feature::LineString then geometry.points
        when RGeo::Feature::Polygon then [geometry.exterior_ring, *geometry.interior_rings].flat_map(&:points)
        when RGeo::Feature::GeometryCollection then (0...geometry.num_geometries).flat_map { |index| points_of(geometry.geometry_n(index)) }
        else []
        end
      end

      def line?(geometry)
        RGeo::Feature::LineString.check_type(geometry) || RGeo::Feature::MultiLineString.check_type(geometry)
      end

      # [west, south, east, north], the order of a GeoJSON bbox.
      def bounding_box(points)
        return if points.empty?

        longitudes, latitudes = points.map { |point| [point.x, point.y] }.transpose

        [longitudes.min, latitudes.min, longitudes.max, latitudes.max]
      end

      # Longitude and latitude only: the parser gives a 2D geometry an elevation of 0.0, which would
      # read as sea level.
      def coordinates(point)
        [point.x, point.y] if point
      end
    end
  end
end
