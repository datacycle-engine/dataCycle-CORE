# frozen_string_literal: true

module DataCycleCore
  module StoredFilterExtensions
    # The things a stored filter selects, and the queries that select them: #apply for the filter called
    # directly, #apply_nested for the filter nested in another one.
    module Things
      extend ActiveSupport::Concern

      # Return the things of this filter without any ordering.
      #
      # `apply_order_parameters!` always applies a sort - it falls back to the default one - so every
      # consumer that treats the result as a set has to strip it again: `SELECT DISTINCT` next to an
      # ORDER BY expression that is not in the select list is rejected by Postgres (a filter sorted by
      # name orders by `sort_translation.content ->> 'name'`), `find_in_batches` discards the order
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
      # Like #things_nested without a locale, the ids match in every locale (see #apply_nested).
      def thing_ids_nested
        clear_thing_cache! if parameters_changed? && !new_record?
        @thing_ids_nested ||= things_nested.except(:order).pluck(:id)
      end

      # Return the list of things for the filter result.
      def things(**)
        clear_thing_cache! if parameters_changed? && !new_record?
        @things ||= apply(**).query
      end

      # Return a nested variant of `things` suitable for embedding in other queries (see #apply_nested).
      # Only the variant without +locale+ is memoized: one instance can be nested in queries of different
      # locales.
      #
      # @param locale [Array<String>, String, nil] the locale of the query this filter is nested in
      # @return [ActiveRecord::Relation]
      def things_nested(locale: nil)
        return apply_nested(locale:).query if locale.present?

        clear_thing_cache! if parameters_changed? && !new_record?
        @things_nested ||= apply_nested.query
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
      #
      # The block narrows the query further before the user filters, which come last: Postgres reorders
      # joins only among the first 8 relations (join_collapse_limit) and keeps the written order beyond.
      # Each not_union_filter_ids user filter adds at least one relation, so the 4 api ones of
      # Rheinland-Pfalz pushed a watch list's EXISTS past that limit, and Postgres hashed all 9.5M
      # translations before narrowing to the watch list's 4 contents (#53697).
      #
      # @yieldparam search [DataCycleCore::Filter::Search] the query with this filter's own parameters
      # @yieldreturn [DataCycleCore::Filter::Search] the query narrowed by the caller
      def apply(query: nil, skip_ordering: false, watch_list: nil)
        self.query = query || (cached_result? ? cached_query : default_query(include_embedded:))

        apply_filter_parameters!
        apply_order_parameters!(watch_list) unless skip_ordering
        self.query = yield(self.query) if block_given?
        apply_user_filter_parameters!

        self.query
      end

      # Build and return the nested query form of this stored filter, without ordering.
      #
      # Nested in another filter, it is evaluated in that filter's +locale+, as if it were called directly
      # (test/models/filter/nested_stored_filter_locale_test.rb). Without +locale+ it matches in every
      # locale, which permissions, linked contents and exports rely on, and so does a cached filter: its
      # cache is built that way. It starts from all things, not only those translated in +locale+: the
      # outermost query requires that translation, and requiring it again on every level made large
      # combined searches about 40% slower.
      #
      # @param locale [Array<String>, String, nil] the locale of the query this filter is nested in
      # @return [DataCycleCore::Filter::Search]
      def apply_nested(locale: nil)
        self.query = if cached_result?
                       cached_query(locale: 'all')
                     else
                       default_query(locale:, include_embedded:, query: default_query(locale: 'all', include_embedded:).query)
                     end
        apply_filter_parameters!
        apply_user_filter_parameters!

        query.reset_sort
      end

      private

      def clear_thing_cache!
        remove_instance_variable(:@thing_ids) if instance_variable_defined?(:@thing_ids)
        remove_instance_variable(:@thing_ids_nested) if instance_variable_defined?(:@thing_ids_nested)
        remove_instance_variable(:@things) if instance_variable_defined?(:@things)
        remove_instance_variable(:@things_nested) if instance_variable_defined?(:@things_nested)
      end

      # @param query [ActiveRecord::Relation, nil] the things to start from; without it, the things that
      #   have a translation in +locale+
      def default_query(include_embedded: false, locale: language, query: nil)
        locale = Array.wrap(locale).presence
        locale = nil if locale&.include?('all')

        DataCycleCore::Filter::Search.new(
          locale:,
          include_embedded: include_embedded || false,
          cached_result:,
          query:
        )
      end
    end
  end
end
