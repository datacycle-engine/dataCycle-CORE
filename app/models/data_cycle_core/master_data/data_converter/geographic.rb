# frozen_string_literal: true

module DataCycleCore
  module MasterData
    module DataConverter
      # Geographic values of DataConverter, which extends this module, so they are asked there
      # (DataConverter.string_to_geographic, DataConverter.long_geometry).
      module Geographic
        # WKT of every geometry type that can run to thousands of points; a POINT stays short.
        LONG_GEOMETRY_WKT = /\A(?:MULTIPOINT|(?:MULTI)?LINESTRING|(?:MULTI)?POLYGON|GEOMETRYCOLLECTION)(?: Z| M| ZM)? ?\(/

        # Converts a geographic object to a string.
        #
        # @param value [Object] Geographic object or string
        # @return [String, nil] String representation
        # @raise [RGeo::Error::ParseError] If input is invalid
        def geographic_to_string(value)
          return nil if value.blank?
          return value if value.is_a?(::String) && string_to_geographic(value).methods.include?(:geometry_type)
          raise RGeo::Error::ParseError, 'expected a geographic object of some sorts' unless value.methods.include?(:geometry_type)

          value.to_s
        end

        # Converts a string into a geographic object.
        #
        # @param value [String, Object] Input value
        # @return [Object, nil] Geographic object
        # @raise [RGeo::Error::ParseError] If input is invalid
        def string_to_geographic(value)
          return if value.blank?
          return value if value.try(:is_3d?)

          value = value.to_s
          raise RGeo::Error::ParseError, 'expected a string containing geographic data of some sorts' unless value.is_a?(::String)

          factory_options = {
            srid: 4326,
            has_z_coordinate: true,
            uses_lenient_assertions: true,
            wkt_parser: { support_wkt12: true },
            wkt_generator: { convert_case: :upper, tag_format: :wkt12 }
          }

          RGeo::Geographic.spherical_factory(**factory_options).parse_wkt(value)
        end

        # A value that is such a geometry, for a reader that must not take it in whole: the WKT of a
        # ten-stage tour's line runs to 724 kB (Mcp::ContentPayload summarizes it, the
        # descriptionPixie leaves it out). A text that only looks like WKT -- a title
        # "POLYGON (Live)" -- does not parse and is none.
        #
        # @param value [Object]
        # @return [RGeo::Feature::Geometry, nil] the parsed geometry, nil for any other value
        def long_geometry(value)
          return unless value.is_a?(::String) && value.match?(LONG_GEOMETRY_WKT)

          string_to_geographic(value)
        rescue RGeo::Error::ParseError
          nil
        end
      end
    end
  end
end
