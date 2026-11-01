# frozen_string_literal: true

module DataCycleCore
  # Mögliche Filter-Parameter: c, t, v, m, n, q
  #
  # c => one of 'd', 'a', 'p', 'u', 'uf'                | für 'default', 'advanced', 'permanent advanced', 'user', 'user forced'
  #
  # t => String                                         | der Filtertyp (die Methode, die auf die Query ausgeführt wird, z.B. 'concept_ids')
  #
  # v => String, Array, Hash                            | der übergebene Wert für die Filtermethode (z.B. ['a9b25ff1-5af2-4f21-b61e-408812e14b0d'])
  #
  # m => 'i', 'e', 'g', 'l', 'u', 'n', 's', 'b', 'p'    | Filtermethode, 'include', 'exclude', 'greater', 'lower', 'neutral', 'like', 'notLike', 'blank', 'present'
  #
  # n => String                                         | das Filterlabel (z.B. 'Inhaltspools')
  #
  # q => String (Optional)                              | Ein spezifischer Query-Pfad für das Attribut (z.B. metadata ->> 'width') || type
  class StoredFilter < Collection
    include StoredFilterExtensions::Cachable
    include StoredFilterExtensions::SortParamTransformations
    include StoredFilterExtensions::FilterParamsTransformations
    include StoredFilterExtensions::FilterParamsHashParser
    include StoredFilterExtensions::SimilaritySources
    include StoredFilterExtensions::ApiLinkedFilter
    include StoredFilterExtensions::References

    attribute :parameters, :'stored_filter/parameters'

    # #50673: last opened first; updated_at only moves on edits (see FilterConcern#apply_filter)
    scope :recently_seen, -> { order(seen_at: :desc) }

    attr_accessor :query, :include_embedded
    # Resolved user filters (see FilterParamsHashParser#apply_user_filter), applied live on top of the
    # (cached or live) base query. Kept out of the persisted `parameters`: writing them there would flip
    # `parameters_changed?` and disable the query cache (see Cachable#cached_result?). Never persisted.
    attr_writer :user_filter_parameters

    # Resolved user filters (never nil), defaulting to an empty array so callers can freely `+`/`push`.
    def user_filter_parameters
      @user_filter_parameters ||= []
    end

    # The effective filter set: base `parameters` plus the resolved user filters. Used only to render the
    # dashboard filter chips (see FilterConcern#get_filtered_results) - a read-only view, never persisted.
    # `apply_specific_user_filter` already dedups `user_filter_parameters` against `parameters`, so a plain
    # concatenation introduces no duplicates.
    def parameters_with_user_filters
      parameters.to_a + user_filter_parameters
    end

    API_V4_TYPE = 'dc:DynamicCollection'
    KEYS_FOR_TYPE_EQUALITY = ['t', 'c', 'n', 'q'].freeze

    after_destroy :drop_sql_representation!
    after_save :sync_sql_representation!, if: :sql_representation_update_needed?

    # Return the things of this filter without any ordering.
    #
    # `apply_order_parameters!` always applies a sort - it falls back to the default one - so every
    # consumer that treats the result as a set has to strip it again: `SELECT DISTINCT` next to an
    # ORDER BY expression that is not in the select list is rejected by Postgres (a filter sorted by
    # name orders by `thing_translations.content ->> 'name'`), `find_in_batches` discards the order
    # with a warning, and for a membership check the sort is pure overhead.
    #
    # WatchList answers the same message, so a collection of either type can be used interchangeably.
    #
    # @return [ActiveRecord::Relation]
    def unsorted_things(**)
      things(skip_ordering: true, **).except(:order)
    end

    # Return the list of thing ids that match this stored filter.
    def thing_ids
      clear_thing_cache! if parameters_changed? && !new_record?
      @thing_ids ||= unsorted_things.pluck(:id)
    end

    # Return the list of thing ids for nested queries.
    #
    # Nested queries ignore ordering and locale, as these are handled in the base query.
    def thing_ids_nested
      clear_thing_cache! if parameters_changed? && !new_record?
      @thing_ids_nested ||= things_nested.except(:order).pluck(:id)
    end

    # Return the list of things for the filter result.
    def things(**)
      clear_thing_cache! if parameters_changed? && !new_record?
      @things ||= apply(**).query
    end

    # Return a nested variant of `things` suitable for embedding in other queries.
    #
    # Nested queries ignore ordering and locale, as these are handled in the base query.
    def things_nested(**)
      clear_thing_cache! if parameters_changed? && !new_record?
      @things_nested ||= apply_nested(**).query
    end

    # Reload the record and clear cached query/ids to ensure up-to-date results.
    def reload(options = nil)
      clear_thing_cache!
      super
    end

    # Build and return the query for this stored filter.
    #
    # Parameters:
    # - `query`: a base query to apply filters to.
    # - `skip_ordering`: whether to avoid applying order parameters.
    # - `watch_list`: optional ordering context if applying order parameters.
    def apply(query: nil, skip_ordering: false, watch_list: nil)
      self.query = query || (cached_result? ? cached_query : default_query(include_embedded:))

      apply_filter_parameters!
      apply_order_parameters!(watch_list) unless skip_ordering

      self.query
    end

    # Build and return the nested query form of this stored filter;
    #
    # Nested queries ignore ordering and locale, as these are handled in the base query.
    def apply_nested
      self.query = cached_result? ? cached_query(locale: 'all') : default_query(locale: 'all', include_embedded:)
      apply_filter_parameters!

      query.reset_sort
    end

    # Compare two filter parameter hashes for type-equality.
    #
    # Only a subset of keys are considered relevant for determining whether two filters are of the same type;
    # context (`c`) may be ignored by the caller when `consider_context` is false.
    def filter_type_equal?(filter1, filter2, consider_context: true)
      keys = KEYS_FOR_TYPE_EQUALITY
      keys -= ['c'] unless consider_context
      filter1.slice(*keys) == filter2.slice(*keys)
    end

    # Compare two filter parameter hashes for full equality.
    #
    # Takes into account values, the query method each runs - with `m` 'e', `content_ids` runs
    # `not_content_ids` - and composite `union` filters, branch by branch.
    def filter_equal?(filter1, filter2, consider_context: true)
      keys = KEYS_FOR_TYPE_EQUALITY
      keys -= ['c'] unless consider_context
      keys += ['v']

      return false unless DataCycleCore::Type::StoredFilter::Parameters.query_method(filter1) == DataCycleCore::Type::StoredFilter::Parameters.query_method(filter2)

      if filter1['t'] == 'union'
        keys -= ['v']
        # another type's v holds values, not branches to compare a union's with
        return false unless filter2['t'] == 'union'

        # a branch is a filter or a list of filters, and applies as that list either way
        branches1, branches2 = [filter1, filter2].map { |f| DataCycleCore::Type::StoredFilter::Parameters.union_branches(f['v']).map { |b| Array.wrap(b) } }
        return false unless branches1.size == branches2.size &&
                            branches1.zip(branches2).all? do |b1, b2|
                              b1.size == b2.size && b1.zip(b2).all? { |f1, f2| filter_equal?(f1, f2, consider_context:) }
                            end
      end

      filter1.slice(*keys) == filter2.slice(*keys)
    end

    # Build a UI-friendly select option representation for this stored filter used in dropdowns.
    def to_select_option(locale = DataCycleCore.ui_locales.first)
      DataCycleCore::Filter::SelectOption.new(
        id:,
        name: ActionController::Base.helpers.safe_join([
          ActionController::Base.helpers.tag.i(class: 'fa dc-type-icon stored_filter-icon'),
          name.presence || '__DELETED__'
        ].compact, ' '),
        html_class: model_name.param_key,
        dc_tooltip: "#{model_name.human(count: 1, locale:)}: #{name.presence || '__DELETED__'}",
        class_key: model_name.param_key
      )
    end

    # Validate a content item by performing a duplicate search based on the provided primary key and content data.
    def self.validate_by_duplicate_search(content, datahash, primary_key, _current_user, active_ui_locale)
      return {} if datahash.blank? || primary_key.blank? || content.properties_for(primary_key)['type'] != 'string'

      value = datahash&.dig(primary_key)

      return {} if value.blank?

      data_type_definition = content.properties_for('data_type') || content.properties_for('schema_types')
      tree_label = data_type_definition&.dig('tree_label')
      internal_name = content.respond_to?(:data_type) ? data_type_definition&.dig('default_value') : content.schema_ancestors&.flatten&.last
      concept_ids = DataCycleCore::Concept.for_tree(tree_label).with_internal_name(internal_name).pluck(:id)

      filter = new(language: [I18n.locale.to_s], parameters: [
                     {
                       'c' => 'a',
                       'n' => I18n.t('common.searchterm', locale: active_ui_locale),
                       't' => 'fulltext_search',
                       'v' => value,
                       'identifier' => SecureRandom.hex(10)
                     },
                     {
                       'c' => 'a',
                       'm' => 'i',
                       'n' => tree_label,
                       't' => 'concept_ids',
                       'v' => concept_ids,
                       'identifier' => SecureRandom.hex(10)
                     }
                   ])

      filter.readonly!

      duplicate_count = filter.unsorted_things.size

      return {} if duplicate_count.zero?

      dup_confirm_diag = <<~DIAG.squish
        <p>#{I18n.t('duplicate_search.found_html', count: duplicate_count, locale: active_ui_locale)}!</p>
        <p>#{I18n.t('duplicate_search.continue_creation', locale: active_ui_locale)}</p>
      DIAG

      content.warnings.add(primary_key, I18n.t('duplicate_search.found_html', count: duplicate_count, locale: active_ui_locale))

      {
        duplicate_search: {
          count: duplicate_count,
          popup_text: dup_confirm_diag,
          filter_params: filter.parameters
        }
      }
    end

    # Create a `StoredFilter` instance from a property definition hash used in schema/property descriptors.
    #
    # Supports both `stored_filter` (explicit parameters) and `template_name` shorthand.
    def self.from_property_definition(definition)
      raise ArgumentError, 'definition must be a Hash' unless definition.is_a?(::Hash)

      if definition.key?('stored_filter')
        new(parameters: definition['stored_filter'])
      elsif definition.key?('template_name')
        new(parameters: [{
          't' => 'template_names',
          'v' => definition['template_name']
        }])
      else
        raise ArgumentError, "Invalid definition: #{definition}"
      end
    end

    # Build a lightweight copy of this stored filter suitable for embedding in other objects.
    def to_stored_filter
      self.class.new(parameters:, sort_parameters:, linked_stored_filter_id:)
    end

    # API v4 type string used by external clients.
    def api_v4_type
      API_V4_TYPE
    end

    # Derive the database representation name used for SQL-resolved filters.
    #
    # Returns nil if the record has no id.
    def sql_representation_name
      return if id.blank?

      "stored_filter_#{id.to_s.tr('-', '_')}"
    end

    # Filter types a request may not name: the object browser and the map editor drop them
    # (ApplicationController#sanitize_request_filters), and the dashboard takes a similar_to filter
    # only for a source it checked (StoredFilterExtensions::SimilaritySources).
    SERVER_ONLY_FILTER_TYPES = ['similar_to'].freeze

    # @param filter [Hash] a request-supplied filter parameter
    # @return [Boolean] whether a request may hand it in
    def self.request_filter?(filter)
      SERVER_ONLY_FILTER_TYPES.exclude?(filter['t'].to_s)
    end

    # Whether a submitted filter would narrow nothing, and is therefore dropped before it reaches the
    # query or the chips. Usually that means an empty value.
    #
    # Both paths that drop a filter have to reach the same verdict: FilterConcern#pre_filters for a
    # submitted dashboard, and the add_tag_group view for the chip the open form rebuilds on every
    # change. A helper cannot serve the first of those - the api controllers descend from
    # ActionController::API, whose helpers proxy carries none of the application helpers.
    #
    # export_status is the one type with a required part, the status: a value selecting none asks
    # exactly what the external_system filter with type 'export' already answers. Which values count
    # as a selection is the query's own rule, so this asks it rather than inspecting `v` a second
    # time here - see Filter::Common::External.export_status_values.
    #
    # similar_to narrows only with a content or a term as its source, the sources a request may give:
    # the rows "Ähnlich zu" and "Bilder zu" always carry their space and bounds, so their value is
    # never empty, and cleared they name none - see
    # StoredFilterExtensions::SimilaritySources.names_similarity_source?.
    #
    # A union narrows only through its branches, so its value counts by them - see
    # Type::StoredFilter::Parameters.union_branches.
    def self.narrows_nothing?(filter)
      value = filter['v']
      return DataCycleCore::Filter::Common::External.export_status_values(value).blank? if filter['t'] == 'export_status'
      return !names_similarity_source?(value) if filter['t'] == DataCycleCore::StoredFilterExtensions::SimilaritySources::FILTER_TYPE

      value = DataCycleCore::Type::StoredFilter::Parameters.union_branches(value) if filter['t'] == 'union'
      DataCycleCore::DataHashService.blank?(value)
    end

    # Drop the persisted SQL representation for this stored filter, if it exists.
    def drop_sql_representation!
      return if sql_representation_name.blank?

      self.class.connection.execute("DROP FUNCTION IF EXISTS public.#{sql_representation_name}()")
    end

    # Create or replace the SQL representation of this stored filter.
    #
    # A SQL representation is only created for named stored filters.
    # If a stored filter is "deleted" by removing its name, the SQL representation is therefore dropped as well.
    def sync_sql_representation!
      return if sql_representation_name.blank?
      return drop_sql_representation! if name.blank?

      cached_before = cached_result
      # `except(:order)` strips the default ORDER BY: the representation is consumed as a
      # membership set, so any ordering is pure overhead (a wasted sort on every resolve).
      filter_sql = DataCycleCore::Filter::Common::ConceptArea.without_polygon_bounds do
        cached(false).apply(skip_ordering: true).except(:order).select(:id).to_sql
      end
      self.cached_result = cached_before

      # Use a randomized dollar-quote tag guaranteed not to occur in the body, so a filter
      # value containing a literal "$func$" cannot break out of the function definition (SQL injection).
      quote_tag = "dc_sql_repr_#{SecureRandom.hex(16)}"
      quote_tag = "dc_sql_repr_#{SecureRandom.hex(16)}" while filter_sql.include?("$#{quote_tag}$")

      self.class.connection.execute(<<~SQL.squish)
        CREATE OR REPLACE FUNCTION public.#{sql_representation_name}()
        RETURNS SETOF uuid
        LANGUAGE sql
        STABLE
        SET search_path = public
        AS $#{quote_tag}$
          #{filter_sql}
        $#{quote_tag}$;
      SQL
    end

    private

    def sql_representation_update_needed?
      saved_change_to_id? ||
        saved_change_to_name? ||
        saved_change_to_parameters? ||
        (respond_to?(:saved_change_to_sort_parameters?) && saved_change_to_sort_parameters?)
    end

    def clear_thing_cache!
      remove_instance_variable(:@thing_ids) if instance_variable_defined?(:@thing_ids)
      remove_instance_variable(:@thing_ids_nested) if instance_variable_defined?(:@thing_ids_nested)
      remove_instance_variable(:@things) if instance_variable_defined?(:@things)
      remove_instance_variable(:@things_nested) if instance_variable_defined?(:@things_nested)
    end

    def locale
      return if language.blank?
      return if language&.include?('all')

      language
    end

    def default_query(include_embedded: false, locale: language)
      locale = Array.wrap(locale).presence
      locale = nil if locale&.include?('all')

      DataCycleCore::Filter::Search.new(
        locale:,
        include_embedded: include_embedded || false,
        cached_result:
      )
    end
  end
end
