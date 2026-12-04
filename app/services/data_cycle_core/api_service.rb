# frozen_string_literal: true

module DataCycleCore
  module ApiService
    include FilterValidation
    include FilterApplication
    include SimilarToFilterApplication
    include AttributeMapping

    API_SCHEDULE_ATTRIBUTES = [:eventSchedule, :openingHoursSpecification, :'dc:diningHoursSpecification', :schedule, :hoursAvailable, :validitySchedule].freeze
    API_DATE_RANGE_ATTRIBUTES = [:'dct:modified', :'dct:created', :'dc:touched'].freeze
    API_RELATIVE_DATE_ATTRIBUTES = (API_SCHEDULE_ATTRIBUTES + API_DATE_RANGE_ATTRIBUTES).freeze
    RELATION_FILTER_TYPES = [
      *Content::Content::LINKED_PROPERTY_TYPES,
      *Content::Content::EMBEDDED_PROPERTY_TYPES
    ].freeze

    def list_api_deleted_request(contents)
      contents.async_total_count unless @permitted_params.dig(:section, :meta)&.to_i&.zero?

      json_context = api_plain_context(@language)
      json_contents = contents.map do |item|
        Rails.cache.fetch(api_v4_cache_key(item, @language, @include_parameters, @fields_parameters), expires_in: 1.year + Random.rand(7.days)) do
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

    # The condition of a dct:modified, dct:created or dct:deleted filter on the classification trees
    # and the deleted things endpoints. It compares by calendar day: { 'max' => '2026-11-30' } takes
    # 2026-11-30 23:59:59 and leaves 2026-12-01 00:00. Comparing the column itself lets an index on it
    # narrow to the range, where `daterange @> column::date` would leave the index only its order.
    # A missing min stands as -infinity, so a row without a value matches neither the condition nor
    # its negation, which notIn takes.
    #
    # @param values [Hash] the filter's bounds, e.g. { 'min' => '2026-11-01', 'max' => '2026-11-30' }
    # @param attribute_path [String] a timestamp column, e.g. 'thing_histories.deleted_at'
    # @return [String] e.g. "thing_histories.deleted_at >= '2026-11-01' AND thing_histories.deleted_at < '2026-12-01'"
    def apply_timestamp_query_string(values, attribute_path)
      from, to = DataCycleCore::Filter::Common::Date.date_from_filter_object(values)
      bounds = [["#{attribute_path} >= ?", from&.to_date || '-infinity']]
      bounds << ["#{attribute_path} < ?", to.to_date.next_day] if to

      bounds.map { |bound| ActiveRecord::Base.sanitize_sql_array(bound) }.join(' AND ')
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
  end
end
