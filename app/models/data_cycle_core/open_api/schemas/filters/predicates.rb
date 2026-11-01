# frozen_string_literal: true

module DataCycleCore
  module OpenApi
    module Schemas
      module Filters
        # Leaf/predicate sub-shapes shared across the filter tree (id lists,
        # attribute bounds, schedule/classification/geo/search predicates) plus
        # a couple of small reusable primitives. Extended into Filters so its
        # methods are available as Filters.* module methods (mirrors Localizable).
        module Predicates
          # Reusable { in: bound, notIn: bound } wrapper shape, optionally with
          # extra sibling properties (e.g. geo_filter's withGeometry).
          def in_not_in(bound, **extra_properties)
            {
              'type' => 'object',
              'properties' => {
                'in' => bound,
                'notIn' => bound,
                **extra_properties
              }
            }
          end

          # { in: [String], notIn: [String] } — the id-list filter shape.
          def id_in_not_in
            in_not_in(string_array)
          end

          # An attribute condition: { in: bound, notIn: bound }.
          def attribute_condition
            in_not_in(attribute_bound)
          end

          # The comparison bound of an attribute filter.
          def attribute_bound
            {
              'type' => 'object',
              'properties' => {
                'max' => attribute_min_max,
                'min' => attribute_min_max,
                'equals' => number_or_string,
                'like' => { 'type' => 'string' },
                'bool' => { 'type' => 'boolean' }
              }
            }
          end

          # min/max of an attribute: a number, a date or a string - or a RelativeDate for the
          # attributes ApiService::API_RELATIVE_DATE_ATTRIBUTES lists, mirroring the contract routing.
          def attribute_min_max
            {
              'oneOf' => [{ 'type' => 'number' }, { 'type' => 'string' }, ref('RelativeDate')],
              'description' => t('filter.attribute_min_max', attributes: DataCycleCore::ApiService::API_RELATIVE_DATE_ATTRIBUTES.join(', '))
            }
          end

          # A date or date-time, or a RelativeDate.
          def date_bound
            { 'oneOf' => [{ 'type' => 'string' }, ref('RelativeDate')], 'description' => t('filter.min_max') }
          end

          # A bound relative to the request time, as BaseContract::RELATIVE_DATE validates it.
          def relative_date
            {
              'type' => 'object',
              'description' => t('filter.relative_date'),
              'required' => ['n'],
              'properties' => {
                'n' => { 'type' => 'integer', 'minimum' => 0 },
                'unit' => { 'type' => 'string', 'enum' => DataCycleCore::Filter::Common::Date::RELATIVE_DATE_UNITS, 'default' => 'day' },
                'mode' => { 'type' => 'string', 'enum' => DataCycleCore::Filter::Common::Date::RELATIVE_DATE_MODES, 'default' => 'm' }
              }
            }
          end

          # schedule filter: { in: {min,max}, all: { in: {min,max} } }.
          def schedule_filter
            min_max = {
              'type' => 'object',
              'properties' => {
                'min' => date_bound,
                'max' => date_bound
              }
            }
            {
              'type' => 'object',
              'properties' => {
                'in' => min_max,
                'all' => {
                  'type' => 'object',
                  'description' => t('filter.schedule_all'),
                  'properties' => { 'in' => min_max }
                }
              }
            }
          end

          # dc:classification / classifications filter: { in: subtree, notIn: subtree }.
          def classification_filter
            subtree = {
              'type' => 'object',
              'properties' => {
                'withSubtree' => string_array,
                'withoutSubtree' => string_array
              }
            }
            in_not_in(subtree)
          end

          # geo filter: { in: geoInner, notIn: geoInner, withGeometry: Boolean }.
          def geo_filter
            in_not_in(geo_inner, 'withGeometry' => { 'type' => 'boolean' })
          end

          # The inner geo predicate (box / perimeter / shapes / geoShape).
          def geo_inner
            {
              'type' => 'object',
              'properties' => {
                'box' => { 'type' => 'array', 'items' => { 'type' => 'number' }, 'description' => t('filter.geo_box') },
                'perimeter' => { 'type' => 'array', 'items' => { 'type' => 'number' }, 'description' => t('filter.geo_perimeter') },
                'shapes' => string_array,
                'geoShape' => {
                  'type' => 'object',
                  'properties' => {
                    'polygon' => { 'type' => 'string', 'description' => t('filter.geo_shape') },
                    'line' => { 'type' => 'string', 'description' => t('filter.geo_shape') }
                  }
                }
              }
            }
          end

          # search / q: either a plain string or { value, fields }.
          def search_filter
            {
              'oneOf' => [
                { 'type' => 'string' },
                {
                  'type' => 'object',
                  'properties' => {
                    'value' => { 'type' => 'string' },
                    'fields' => { 'type' => 'string', 'description' => t('filter.search_fields') }
                  }
                }
              ]
            }
          end

          # duplicateCandidates: { exists, minScore, maxScore, method }, mirroring
          # BaseContract::DUPLICATE_CANDIDATE_FILTER. `exists` is the only key that
          # can also EXCLUDE contents (false = only those without candidates); the
          # score bounds and the method narrow the candidates that count.
          def duplicate_candidate_filter
            {
              'type' => 'object',
              'properties' => {
                'exists' => { 'type' => 'boolean', 'description' => t('filter.duplicate_candidates_exists') },
                'minScore' => { 'type' => 'number', 'description' => t('filter.duplicate_candidates_min_score') },
                'maxScore' => { 'type' => 'number', 'description' => t('filter.duplicate_candidates_max_score') },
                'method' => { 'type' => 'string', 'description' => t('filter.duplicate_candidates_method') }
              }
            }
          end

          # identifier: { value, propertyID, primary }, mirroring BaseContract::IDENTIFIER_FILTER,
          # which knows no `notIn`.
          def identifier_filter
            {
              'type' => 'object',
              'description' => t('filter.identifier'),
              'properties' => {
                'value' => identifier_condition(t('filter.identifier_value')),
                'propertyID' => identifier_condition(t('filter.identifier_property_id')),
                'primary' => { 'type' => 'boolean', 'description' => t('filter.identifier_primary') }
              }
            }
          end

          # { in: { equals, like } } — one field of an identifier entry.
          def identifier_condition(description)
            {
              'type' => 'object',
              'description' => description,
              'properties' => {
                'in' => {
                  'type' => 'object',
                  'description' => t('filter.identifier_match'),
                  'properties' => {
                    'equals' => { 'oneOf' => [{ 'type' => 'string' }, { 'type' => 'integer' }] },
                    'like' => { 'type' => 'string' }
                  }
                }
              }
            }
          end

          # similarTo: the semantic neighbourhood of a content or of a freetext term, mirroring
          # BaseContract::SIMILAR_TO_FILTER.
          def similar_to_filter
            {
              'type' => 'object',
              'properties' => {
                'thing' => { 'type' => 'string', 'format' => 'uuid', 'description' => t('filter.similar_to_thing') },
                'query' => { 'type' => 'string', 'description' => t('filter.similar_to_query') },
                'externalSystem' => { 'type' => 'string', 'description' => t('filter.similar_to_external_system') },
                'maxDistance' => { 'type' => 'number', 'description' => t('filter.similar_to_max_distance') }
              }
            }
          end

          # An object whose values are nested filters (graph / linked).
          def nested_filter_map(description)
            {
              'type' => 'object',
              'description' => description,
              'additionalProperties' => { '$ref' => DataCycleCore::OpenApi::Schemas::Filters::FILTER_REF }
            }
          end

          # Reusable { type: array, items: string }. Carries the AND/OR gotcha:
          # several entries = AND, one comma-separated entry = OR.
          def string_array
            { 'type' => 'array', 'items' => { 'type' => 'string' }, 'description' => t('filter.string_list') }
          end

          # Reusable oneOf [number, string] (numbers, dates or plain strings).
          def number_or_string
            { 'oneOf' => [{ 'type' => 'number' }, { 'type' => 'string' }] }
          end
        end
      end
    end
  end
end
