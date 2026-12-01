# frozen_string_literal: true

module DataCycleCore
  module Filter
    # Which methods of Search a filter parameter may run. A stored search, a dashboard request and an
    # object browser definition all name the method to run, and a request names any it likes: each
    # one has to be a filter, never QueryBuilder#where with an SQL string or #instance_eval with Ruby.
    module FilterMethods
      extend ActiveSupport::Concern

      # Where the public methods of Search that narrow nothing come from: QueryBuilder's own and every
      # Object method with them, the sorts, which sort parameters choose, the tsquery helpers and the
      # typeahead readers, which return words rather than a query.
      NOT_FILTER_METHOD_SOURCES = [QueryBuilder, Sortable, DataCycleCore::Common::TsQueryHelpers, Common::Typeahead].freeze
      # The public methods of the filter modules that serve other callers rather than filter parameters.
      NOT_FILTER_METHODS = [:content_includes, :union_filter].freeze

      class_methods do
        # Whether a filter parameter may run +name+ on the query: StoredFilter#apply_single_filter! runs
        # the method its `t` names, and Search#boolean, Common::User#user and Common::Geo#geo_filter the
        # one their `q` or `n` names. Every public method of a filter module is one - Common::*, Search
        # itself and what gems and hosts prepend - so a helper in a filter module has to be private.
        #
        # @param name [String, Symbol, nil] a query method, see Type::StoredFilter::Parameters.query_method
        # @return [Boolean]
        def filter_method?(name)
          name = name.to_s

          public_method_defined?(name) &&
            NOT_FILTER_METHODS.exclude?(name.to_sym) &&
            NOT_FILTER_METHOD_SOURCES.none? { |source| source.public_method_defined?(name) }
        end
      end

      private

      # Runs the filter a filter parameter names in its `q` or `n`, on the value it carries for that
      # filter - the way StoredFilter#apply_single_filter! runs the one its `t` names. A server-only
      # filter (StoredFilter::SERVER_ONLY_FILTER_TYPES) is refused: no `boolean`, `user` or `geo_filter`
      # names it, and a request naming it here would bypass the checks it gets as a `t`:
      # StoredFilter.request_filter? and StoredFilterExtensions::SimilaritySources.
      #
      # @param name [String, nil] the filter to run
      # @param value [Object] the filter parameter's `v`
      # @return [DataCycleCore::Filter::Search]
      def apply_named_filter(name, value)
        raise DataCycleCore::Error::Filter::UnknownFilterMethodError, name unless self.class.filter_method?(name) && DataCycleCore::StoredFilter::SERVER_ONLY_FILTER_TYPES.exclude?(name.to_s)

        send(name, value)
      end
    end
  end
end
