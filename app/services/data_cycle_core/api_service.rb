# frozen_string_literal: true

module DataCycleCore
  module ApiService
    include FilterApplication
    include SimilarToFilterApplication
    include AttributeMapping

    API_SCHEDULE_ATTRIBUTES = [:eventSchedule, :openingHoursSpecification, :'dc:diningHoursSpecification', :schedule, :hoursAvailable, :validitySchedule].freeze
    API_DATE_RANGE_ATTRIBUTES = [:'dct:modified', :'dct:created', :'dc:touched'].freeze
    API_SKIP_ATTRIBUTE_VALIDATION = [:graph, :linked, :attribute].freeze
    API_VALIDATE_ATTRIBUTES = [:'dct:deleted', :slug, :'skos:broader', :'skos:ancestors'].freeze
    API_RELATIVE_DATE_ATTRIBUTES = (API_SCHEDULE_ATTRIBUTES + API_DATE_RANGE_ATTRIBUTES).freeze
    RELATION_FILTER_TYPES = [
      *Content::Content::LINKED_PROPERTY_TYPES,
      *Content::Content::EMBEDDED_PROPERTY_TYPES
    ].freeze

    FORBIDDEN_PARENTS = {
      attribute: [:attribute]
    }.freeze

    def list_api_deleted_request(contents)
      contents.async_total_count unless @permitted_params.dig(:section, :meta)&.to_i&.zero?

      json_context = api_plain_context(@language)
      json_contents = contents.map do |item|
        Rails.cache.fetch(api_v4_cache_key(item, @language, @include_parameters, @fields_parameters, @api_subversion), expires_in: 1.year + Random.rand(7.days)) do
          item.to_api_deleted_list
        end
      end
      list_hash = {
        '@context' => json_context,
        '@graph' => json_contents
      }
      list_hash['links'] = api_plain_links(contents) unless DataCycleCore::ApiRenderer::ThingRendererV4.limit_paging?(@permitted_params)
      list_hash['meta'] = api_plain_meta(contents) unless @permitted_params.dig(:section, :meta)&.to_i&.zero?
      list_hash
    end

    def append_filters(query, parameters)
      return query if parameters&.dig(:content_id).blank?

      content_id = preload_content_ids(parameters[:content_id])
      search = new_thing_search(@language, content_id, true)

      return search if search.none? || query.content_ids(content_id).query.exists?

      search_first = search.first
      related_content_ids = search_first.with_cached_related_contents.where.not(id: search_first.id).pluck(:id)

      return new_thing_search(@language, nil) if related_content_ids.blank?

      if search_first.embedded?
        return new_thing_search(@language, nil) unless query.content_ids(related_content_ids).query.exists?

        search
      elsif query.content_ids(related_content_ids).query.exists?
        return new_thing_search(@language, nil) unless @linked_stored_filter.nil? || @linked_stored_filter.apply.content_ids(content_id).query.exists?

        search
      else
        new_thing_search(@language, nil)
      end
    end

    # preload single content_id if it is a slug to speed up complex queries
    def preload_content_ids(content_id)
      return content_id unless content_id.is_a?(String) && !content_id.uuid?

      DataCycleCore::Thing::Translation
        .where(slug: content_id)
        .pick(:thing_id)
    end

    # Nothing constrains the shape of a request parameter, so a client can send filter[attribute]=x
    # where a hash of nested filters is expected. Each level therefore reports a wrong shape as an
    # invalid_parameter error instead of assuming the value can be walked.
    def validate_api_filters(filters, key_path = [:filter], validator = DataCycleCore::MasterData::Contracts::ApiFilterContract.new)
      return invalid_parameter_errors(parameter_path(key_path), 'must be a hash') unless filters.is_a?(Hash)

      validation_errors = []

      API_SKIP_ATTRIBUTE_VALIDATION.each do |f|
        next if filters[f].blank?

        if FORBIDDEN_PARENTS.key?(f) && key_path&.intersect?(FORBIDDEN_PARENTS[f])
          raise DataCycleCore::Error::Api::BadRequestError.new(
            nested_linked_errors(filters, key_path)
          ), 'API Bad Request Error'
        end

        validation_errors.concat(validate_api_wrapped_filters(filters.delete(f), f, key_path, validator))
      end

      validation_errors.concat(validate_api_union_filters(filters.delete(:union), key_path, validator)) if key_path.exclude?(:union) && filters[:union].present?
      validation_errors.concat(reject_dotted_keys!(filters, key_path))

      validation = validator.call(filters)
      validation_errors.concat(api_errors(validation.errors, key_path)) if validation.errors.to_h.present?
      validation_errors
    end

    # +graph+/+linked+/+attribute+ wrap a hash of nested filters keyed by relation or attribute name.
    # No filter contract declares these wrappers, so this recursion is the only validation they get.
    #
    # A date attribute gets its own contract because its bounds may be relative hashes, which the
    # shared ATTRIBUTE_FILTER must keep rejecting for numeric attributes: their filter would call
    # Hash#to_f and answer with a 500 instead of this 400.
    def validate_api_wrapped_filters(filters, wrapper_key, key_path, validator)
      return invalid_parameter_errors(parameter_path(key_path + [wrapper_key]), 'must be a hash') unless filters.is_a?(Hash)

      filters.flat_map do |key, filter|
        new_filter = API_VALIDATE_ATTRIBUTES.include?(key) ? { key => filter } : filter
        new_key_path = API_VALIDATE_ATTRIBUTES.include?(key) ? key_path : key_path + [wrapper_key, key]
        new_validator = wrapper_key == :attribute && API_RELATIVE_DATE_ATTRIBUTES.include?(key) ? DataCycleCore::MasterData::Contracts::ApiDateAttributeFilterContract.new : validator

        validate_api_filters(new_filter, new_key_path, new_validator)
      end
    end

    # A hash under +union+ would recurse over its [key, value] pairs and report the shape error at
    # filter[union][0], naming an index the request never sent - so it is rejected as a whole.
    def validate_api_union_filters(filters, key_path, validator)
      return invalid_parameter_errors(parameter_path(key_path + [:union]), 'must be an array') unless filters.is_a?(::Array)

      filters.flat_map.with_index do |filter, index|
        validate_api_filters(filter, key_path + [:union, index], validator)
      end
    end

    # dry-schema's validate_keys compares dot-joined key paths, so the literal key of
    # filter[classifications.in.withSubtree] would pass as filter[classifications][in][withSubtree] and
    # reach the filter appliers unvalidated. The keys are removed as well, or the contract would report
    # filter[foo.bar] a second time, as filter[foo][bar].
    def reject_dotted_keys!(filters, key_path)
      filters.keys.flat_map do |key|
        if key.to_s.include?(Dry::Schema::DOT)
          filters.delete(key)
          next invalid_parameter_errors(parameter_path(key_path + [key]), 'is not allowed')
        end

        filters[key].is_a?(Hash) ? reject_dotted_keys!(filters[key], key_path + [key]) : []
      end
    end

    def validate_api_params(unpermitted_params, exceptions = [], validate_params_contract = nil)
      validation_params = unpermitted_params&.deep_symbolize_keys&.except(*exceptions.map(&:to_sym))
      validation_errors = validate_api_filter_params(validation_params)

      validator = validate_params_contract&.new || DataCycleCore::MasterData::Contracts::ApiContract.new
      validation = validator.call(validation_params)
      validation_errors.concat(api_errors(validation.errors)) if validation.errors.to_h.present?

      raise DataCycleCore::Error::Api::BadRequestError.new(validation_errors), 'API Bad Request Error' if validation_errors.present?
    end

    # Validates the filter params, deleting them from +validation_params+ so the remaining keys are left for
    # the params contract, and returns the collected errors. Override to route several filter keys to
    # per-action contracts (see +Api::V4::ClassificationTreesController+).
    def validate_api_filter_params(validation_params)
      return [] if validation_params&.dig(:filter).blank?

      validate_api_filters(validation_params.delete(:filter))
    end

    # only used for classifications + deleted things endpoint
    def apply_timestamp_query_string(values, attribute_path)
      from, to = DataCycleCore::Filter::Common::Date.date_from_filter_object(values)
      date_range = "[#{from&.beginning_of_day},#{to&.end_of_day}]"
      ActiveRecord::Base.send(:sanitize_sql_for_conditions, ["?::daterange @> #{attribute_path}::date", date_range])
    end

    def key_with_ordering(sort)
      DataCycleCore::ApiService.order_key_with_value(sort)
    end

    # The value a sort key takes from the request's filters: the schedule sorts read their filter's
    # range, `similarity` the term of filter[search], and `similarity.semantic` the whole
    # filter[similarTo] (#49844) - not routed through order_constraints, whose Hash branch merges a
    # `relation` key the schedule sorts need and this one would have to strip again.
    #
    # @param key [String] the API sort key, e.g. 'proximity.inTime'
    # @param raw_query_params [Hash] the request's parameters
    # @return [Object, nil] the sort's value, nil where the request names none
    def self.order_value_from_params(key, raw_query_params)
      schedule_order_params = order_constraints[key]&.filter_map do |mapping|
        value = raw_query_params.dig(*mapping)
        if value.is_a?(Hash) && value.key?('all')
          value = value['all'].merge('relation' => 'all') # filter[schedule][all] => sort across all schedule relations
        elsif value.present? && value.is_a?(Hash) && mapping.last != 'schedule'
          value = value.merge('relation' => mapping.last)
        end
        value
      end

      return schedule_order_params if schedule_order_params.present? && ['proximity.occurrence_with_distance', 'proximity.in_occurrence_with_distance', 'proximity.in_occurrence_with_distance_pia'].include?(key)

      return schedule_order_params.first if schedule_order_params.present?
      return raw_query_params.dig(:filter, :similarTo).presence if key == 'similarity.semantic'
      return if key != 'similarity'

      search_value = raw_query_params.dig(:filter, :search) || raw_query_params.dig(:filter, :q)
      value = search_value.is_a?(Hash) ? search_value[:value] : search_value
      return if value.blank?

      search_value
    end

    def self.order_constraints
      {
        'proximity.geographic' => [['filter', 'geo', 'in', 'perimeter']],
        'proximity.inTime' => [
          ['filter', 'schedule'],
          *API_SCHEDULE_ATTRIBUTES.map { |a| ['filter', 'attribute', a.to_s] }
        ],
        'proximity.occurrence' => [
          ['filter', 'schedule'],
          *API_SCHEDULE_ATTRIBUTES.map { |a| ['filter', 'attribute', a.to_s] }
        ],
        'proximity.in_occurrence' => [
          ['filter', 'schedule'],
          *API_SCHEDULE_ATTRIBUTES.map { |a| ['filter', 'attribute', a.to_s] }
        ],
        'proximity.occurrence_with_distance' => [
          ['filter', 'geo', 'in', 'perimeter'],
          *API_SCHEDULE_ATTRIBUTES.map { |a| ['filter', 'attribute', a.to_s] }
        ],
        'proximity.in_occurrence_with_distance' => [
          ['filter', 'geo', 'in', 'perimeter'],
          *API_SCHEDULE_ATTRIBUTES.map { |a| ['filter', 'attribute', a.to_s] }
        ],
        'proximity.in_occurrence_with_distance_pia' => [
          ['filter', 'geo', 'in', 'perimeter'],
          *API_SCHEDULE_ATTRIBUTES.map { |a| ['filter', 'attribute', a.to_s] }
        ]
      }
    end

    def self.additional_advanced_attributes
      DataCycleCore::Feature::AdvancedFilter.available_advanced_attribute_filters
    end

    def self.order_key_with_value(sort)
      match_data = sort.match(/([+-]?)([\w:.@]+)(?:\(([^)]*)\))?/)

      order = match_data[1] == '-' ? 'DESC' : 'ASC'
      key = match_data[2] || sort
      order_value = match_data[3] || nil

      return key, order, order_value
    end

    def self.allowed_thread_count
      (ActiveRecord::Base.connection_pool.size / (ENV['PUMA_MAX_THREADS'] || 5)).to_i
    end

    private

    def parameter_path(key_path)
      key_path.drop(1).inject(key_path.first.to_s) { |a, b| a << "[#{b}]" }
    end

    def new_thing_search(language, ids, embedded = false)
      DataCycleCore::Filter::Search
        .new(
          locale: language,
          query: ids.blank? ? DataCycleCore::Thing.none : DataCycleCore::Thing.limit(1),
          include_embedded: embedded
        )
        .content_ids(ids)
    end

    def api_errors(errors, key_path = [])
      errors.map do |error|
        error_path = error.path.is_a?(::String) ? error.path.split('.') : error.path
        error_path.prepend(*key_path) if key_path.present?

        {
          parameter_path: parameter_path(error_path),
          type: error.path.is_a?(::String) ? 'unknown_parameter' : 'invalid_parameter',
          detail: error.to_s
        }
      end
    end

    def nested_linked_errors(filter, key_path)
      param_path = parameter_path(key_path)

      while filter.is_a?(Hash) && filter.any?
        key = filter.keys.first
        param_path << "[#{key}]"
        filter = filter[key]
      end

      invalid_parameter_errors(param_path, 'is not allowed')
    end

    def invalid_parameter_errors(path, detail)
      [{
        parameter_path: path,
        type: 'invalid_parameter',
        detail: detail
      }]
    end
  end
end
