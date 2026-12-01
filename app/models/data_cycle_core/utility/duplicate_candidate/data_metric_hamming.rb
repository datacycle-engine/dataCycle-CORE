# frozen_string_literal: true

module DataCycleCore
  module Utility
    module DuplicateCandidate
      class DataMetricHamming < Base
        EXCEPT_PROPERTIES = ['slug', 'date_created', 'date_modified', 'date_deleted'].freeze
        WEIGHTING = 5
        DISTANCE_METERS = 100
        PARAMETERS = ['name'].freeze

        class << self
          # Narrows by a trigram similarity of the name of at least name_min_score (0.8 unless the
          # template configures one) and by place first, then scores how much of the rest of the
          # schema two contents share. The name half goes through Base.similar_name_rows and so
          # through Base.same_locale_scope like every other name rule; before that this module
          # compared `content.name` - read in the current locale - against a hard-coded 'de'
          # translation, which crossed the two whenever the current locale was anything else.
          #
          # Its own `similarity(...) > name_min_score` filter reached no index: for an Organization
          # without a primary geometry, Postgres read all 115,000 Organizations and planned a
          # parallel hash anti join over all 424,000 primary geometries, 24 MB of dynamic shared
          # memory per content. dc:duplicates:create_duplicates, one such query per worker thread,
          # failed with `PG::DiskFull: could not resize shared memory segment`.
          #
          # @param content [DataCycleCore::Thing] content to find candidates for
          # @return [Array<Hash>, nil] candidate rows scored by schema overlap, nil when the content
          #   has no name in the current locale
          def duplicates(content:, **)
            return if content.name.blank?

            relevant_schema = relevant_schema(content)
            total = relevant_schema['properties'].size
            relevant_prop_names = relevant_schema['properties'].keys

            name_min_score = duplicate_parameter(content, 'name_min_score')
            rows = similar_name_rows(content, threshold: name_min_score) { |scope| at_same_place(scope, content) }
            return [] if rows.empty?

            content_min_score = duplicate_parameter(content, 'content_min_score')&.*(100) || 80
            DataCycleCore::Thing.where(id: rows.map(&:first)).preload(:translations).filter_map do |d|
              diff = content.diff(d.get_data_hash_partial(relevant_prop_names), relevant_schema)
              score = [0, 100 * (total - (diff.size * WEIGHTING)) / total].max
              { thing_duplicate_id: d.id, method: identifier, score: } if score > content_min_score
            end
          end

          def parameters(content:, **)
            (super + Array.wrap(relevant_schema(content)&.dig('properties')&.keys)).uniq
          end

          private

          def duplicate_parameter(content, parameter)
            return unless feature.enabled?

            feature.configuration(content).dig('parameters', parameter)
          end

          # @param scope [ActiveRecord::Relation] the candidates of +content+
          # @param content [DataCycleCore::Thing] content to find candidates for
          # @return [ActiveRecord::Relation] +scope+ narrowed to the contents whose primary geometry
          #   lies within DISTANCE_METERS of the primary geometry of +content+, or to the contents
          #   without one when +content+ has none
          def at_same_place(scope, content)
            if content.primary_geometry.present?
              scope.joins(:primary_geometry)
                .where(
                  "ST_DWithin(geometries.geom_simple, ST_GeographyFromText(?), #{DISTANCE_METERS})",
                  "SRID=4326;#{content.primary_geometry.geom_simple}"
                )
            else
              scope.where.not(
                DataCycleCore::Geometry.primary.where('geometries.thing_id = things.id').select(1).arel.exists
              )
            end
          end

          def relevant_schema(content)
            except = EXCEPT_PROPERTIES +
                     content.internal_property_names +
                     content.linked_property_names +
                     content.embedded_property_names +
                     content.classification_property_names +
                     content.virtual_property_names
            relevant_schema = content.schema.dup
            relevant_schema['properties'] = relevant_schema['properties'].except(*except)
            relevant_schema
          end
        end
      end
    end
  end
end
