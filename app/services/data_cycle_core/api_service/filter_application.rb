# frozen_string_literal: true

module DataCycleCore
  module ApiService
    # The appliers of the v4 +filter+ parameter: #apply_filters dispatches every key to its
    # apply_<key>_filters method, which turns the key's value into calls on the query object.
    # Mixed into ApiService, so the attribute mappings and error helpers they call still resolve.
    module FilterApplication
      # A value is a hash, a string (+search+, +q+) or, for +union+ and +intersection+, an array of
      # complete filters, which stays an array: Array#to_h would raise on its hashes.
      def apply_filters(query, filters, key_path = [:filter])
        return query if filters.blank?

        filters.each do |filter_k, filter_v|
          filter_v = filter_v.to_h.deep_symbolize_keys if filter_v.respond_to?(:to_h) && !filter_v.is_a?(::Array)
          next if filter_v.blank?

          filter_method_name = "apply_#{filter_k.to_s.underscore_blanks}_filters"
          # TODO: add API error
          next unless respond_to?(filter_method_name)

          query = query_filter_method(filter_method_name, query, filter_v, key_path + [filter_k])
        end

        query
      end

      def apply_classifications_filters(query, filters)
        filters.each do |operator, filter|
          filter_prefix = operator == :notIn ? 'not_' : ''
          filter&.each do |k, v|
            param_to_classifications(v).each do |classifications|
              query = query.send(:"#{filter_prefix}concept_ids_#{k.to_s.underscore}", classifications)
            end
          end
        end
        query
      end

      def apply_creator_filters(query, filters)
        query_method = 'creator'
        filters.each do |operator, values|
          query_method = "not_#{query_method}" if operator == :notIn
          next unless query.respond_to?(query_method)

          values.each do |v|
            query = query.send(query_method, v.split(','))
          end
        end
        query
      end

      alias apply_dc_classification_filters apply_classifications_filters

      # Filters contents by the external system they were imported from (their primary source, +things.external_source_id+).
      # Accepts external system identifiers or UUIDs (plus the literal 'nil' to match contents without a primary source).
      def apply_external_system_filters(query, filters)
        filters.each do |operator, values|
          query_method = operator == :notIn ? 'not_external_source' : 'external_source'
          next unless query.respond_to?(query_method)

          ids = resolve_external_system_ids(Array.wrap(values).flat_map { |v| v.to_s.split(',') }.map(&:strip).compact_blank)
          next if ids.blank?

          query = query.send(query_method, ids)
        end
        query
      end

      # Resolves a mix of external system identifiers and UUIDs to external system UUIDs,
      # preserving the literal 'nil' (used to match contents without a primary source).
      def resolve_external_system_ids(values)
        identifiers, ids = values.partition { |v| v != 'nil' && !v.uuid? }
        ids += DataCycleCore::ExternalSystem.where(identifier: identifiers).pluck(:id) if identifiers.present?
        ids
      end

      # Filters contents by one entry of their rendered +identifier+, see Filter::Common::External#identifier.
      # The values are read through the schema the request was validated against, as in
      # #apply_duplicate_candidates_filters, so +primary+ arrives as a boolean for every notation the
      # contract accepts - +no+ and +0+ included.
      def apply_identifier_filters(query, filters)
        filters = DataCycleCore::MasterData::Contracts::BaseContract::IDENTIFIER_FILTER.call(filters).to_h

        query.identifier({
          value: filters.dig(:value, :in),
          property_id: filters.dig(:propertyID, :in),
          primary: filters[:primary]
        })
      end

      # Restricts the result set by duplicate candidates, so a duplicate review queue can be built
      # without a preconfigured endpoint. Delegates to the existing filter methods
      # (Filter::Common::DuplicateCandidate): +exists+ to #duplicate_candidates, score range and
      # method to #duplicate_candidate_filter.
      # The values are read through the very schema the request was validated against, instead of being
      # coerced a second time by hand: the filter methods compare +exists+ against the string 'true'
      # (+withGeometry+ does the same), so every notation the contract accepts as a boolean has to arrive
      # as one - +no+ and +n+ validate as false for Dry and would otherwise be applied as true, answering
      # a valid request with exactly the opposite set. Score bounds come out as floats in the same step.
      # @param filters [Hash] :exists, :minScore, :maxScore, :method
      def apply_duplicate_candidates_filters(query, filters)
        filters = DataCycleCore::MasterData::Contracts::BaseContract::DUPLICATE_CANDIDATE_FILTER.call(filters).to_h

        query = query.duplicate_candidates(filters[:exists].to_s) if filters.key?(:exists) && query.respond_to?(:duplicate_candidates)

        candidate_filter = {
          'min' => filters[:minScore],
          'max' => filters[:maxScore],
          'method' => filters[:method]
        }.compact_blank

        return query if candidate_filter.blank? || !query.respond_to?(:duplicate_candidate_filter)

        query.duplicate_candidate_filter(candidate_filter)
      end

      def apply_geo_filters(query, filters)
        filters.each do |operator, filter|
          if operator == :withGeometry
            filter_prefix = filter.to_s == 'true' ? '' : 'not_'
            query_method = filter_prefix + operator.to_s.underscore
            query = query.send(query_method)
          else
            filter_prefix = operator == :notIn ? 'not_' : ''
            filter&.each do |k, v|
              query_method = filter_prefix + query_method_mapping(k)
              next unless query.respond_to?(query_method)

              if k == :box
                query = query.send(query_method, *v)
              else
                if k == :perimeter && v.size == 3
                  v = {
                    'lon' => v[0],
                    'lat' => v[1],
                    'distance' => v[2]
                  }
                end
                query = query.send(query_method, v)
              end
            end
          end
        end
        query
      end

      def apply_schedule_filters(query, filters)
        return query.schedule_search(filters.dig(:all, :in), [], include_all: true) if filters.key?(:all)

        query.in_schedule(filters&.dig(:in), 'absolute')
      end

      def apply_attribute_filters(query, filters, key_path = [:filter])
        filters.each do |attribute_key, operator|
          attribute_path = attribute_path_mapping(attribute_key)
          legacy_attribute_path = property_name_mapping(attribute_key)

          if attribute_path.nil? && legacy_attribute_path.nil?
            raise DataCycleCore::Error::Api::BadRequestError.new({
              parameter_path: parameter_path(key_path + [attribute_key]),
              type: 'invalid_parameter',
              detail: 'attribute is unknown'
            }), 'API Bad Request Error'
          end

          operator.each do |k, v|
            query_method = query_method_mapping(attribute_key, v)
            query_method = "not_#{query_method}" if k == :notIn
            next unless query.respond_to?(query_method)

            v = transform_values_for_query(v, attribute_key)

            query = if query.method(query_method)&.parameters&.size == 3
                      if attribute_path != 'absolute' && advanced_attribute_key_by_path(attribute_key).present?
                        query.send(query_method, v, advanced_attribute_type_by_path(attribute_key), attribute_path)
                      else
                        query.send(query_method, v, attribute_path, legacy_attribute_path)
                      end
                    else
                      query.send(query_method, v, attribute_path)
                    end
          end
        end

        query
      end

      def apply_linked_filters(query, linked_filter, key_path = [:filter])
        linked_filter.each do |linked_name, attribute_filter|
          linked_query = DataCycleCore::StoredFilter.new(include_embedded: true).apply_nested

          linked_query = apply_filters(linked_query, attribute_filter, key_path + [linked_name])
          next if linked_query.blank?

          query = query.relation_filter(
            linked_query,
            get_attribute_name_by_api_name(linked_name, key_path, RELATION_FILTER_TYPES)
          )
        end

        query
      end

      def apply_graph_filters(query, graph_filters, key_path = [:filter])
        graph_filters.each do |graph_name, attribute_filter|
          graph_query = DataCycleCore::StoredFilter.new(include_embedded: true).apply_nested

          graph_query = apply_filters(graph_query, attribute_filter, key_path + [graph_name])
          next if graph_query.blank?

          query = query.graph_filter(
            graph_query,
            get_attribute_name_by_api_name(graph_name, key_path, RELATION_FILTER_TYPES),
            'is_linked_to'
          )
        end

        query
      end

      # Each branch is evaluated in the locale of the query it joins (see StoredFilter#apply_nested).
      def apply_union_filters(query, filters, key_path = [:filter])
        branches = filters.map.with_index do |filter, index|
          apply_filters(DataCycleCore::StoredFilter.new(include_embedded: true).apply_nested(locale: query.locale), filter, key_path + [index])
        end

        query.union_filter(branches)
      end

      # Every element is a complete filter that has to match, so a key may repeat across elements -
      # two graph.aggregateRating conditions, each free to match a different rating - which one
      # filter object cannot hold. Applying the elements one after the other to the same query is
      # the AND: every graph filter adds an EXISTS of its own (Filter::Common::Graph).
      def apply_intersection_filters(query, filters, key_path = [:filter])
        filters.each_with_index.reduce(query) do |intersected, (filter, index)|
          apply_filters(intersected, filter, key_path + [index])
        end
      end

      def apply_content_id_filters(query, filters)
        apply_union_filter_methods(query, filters, 'content_ids')
      end

      def apply_filter_id_filters(query, filters)
        apply_union_filter_methods(query, filters, 'filter_ids')
      end

      def apply_watch_list_id_filters(query, filters)
        apply_union_filter_methods(query, filters, 'watch_list_ids')
      end

      def apply_endpoint_id_filters(query, filters)
        apply_union_filter_methods(query, filters, 'union_filter_ids')
      end

      def apply_classification_tree_id_filters(query, filters)
        apply_union_filter_methods(query, filters, 'concept_scheme_ids')
      end

      def apply_search_filters(query, filters)
        query.fulltext_search(filters)
      end

      alias apply_q_filters apply_search_filters

      def apply_union_filter_methods(query, filters, query_method)
        filters.each do |operator, values|
          query_method = "not_#{query_method}" if operator == :notIn
          next unless query.respond_to?(query_method)

          values.each do |v|
            query = query.send(query_method, v.split(','))
          end
        end
        query
      end

      private

      def query_filter_method(filter_method_name, query, value, key_path)
        return unless respond_to?(filter_method_name)

        if method(filter_method_name).parameters.size == 3
          send(filter_method_name, query, value, key_path)
        else
          send(filter_method_name, query, value)
        end
      end

      # @todo: error handling
      # https://jsonapi.org/format/#errors
      def param_to_classifications(classification_string)
        classification_string.map { |classifications|
          classifications.split(',').map(&:strip).compact_blank
        }.reject(&:empty?)
      end
    end
  end
end
