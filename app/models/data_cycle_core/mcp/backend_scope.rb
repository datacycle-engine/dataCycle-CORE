# frozen_string_literal: true

module DataCycleCore
  module Mcp
    # The result space of a mount (`context[:base_query]`): an endpoint's contents on the endpoint
    # mount, every content instance-wide. One class for both, so every tool built on it
    # (search_contents, facet_values, resolve_concepts, ...) runs through exactly the same code on
    # both mounts, and describe_endpoint measures a foreign endpoint as that endpoint's own mount
    # does: the difference is the scope alone, not the tool implementation.
    #
    # The contents are those the user sees in the backend, not through the API: the forced user
    # filters of the backend view that shows them, as the dashboard and a watch list's page apply
    # them. A plain user filter is left out, being a default the user can turn around in the
    # dashboard (the external_user_filter of many hosts), and so are the api ones: an expired content
    # counts here, since core's valid_contents narrows only the API and the object browser.
    class BackendScope
      # @param collection [DataCycleCore::StoredFilter, DataCycleCore::WatchList, nil] nil =
      #   instance-wide (the global mount). The caller is responsible for the user being allowed to
      #   open that endpoint (`can?(:show, collection)`); the user filters here are the visibility of
      #   the CONTENTS.
      # @param language [Array<String>] the data scope, Mcp::QUERY_LANGUAGE unless the endpoint mount
      #   was asked for a language explicitly
      def initialize(current_user:, collection: nil, language: DataCycleCore::Mcp::QUERY_LANGUAGE)
        @current_user = current_user
        @collection = collection
        @language = language
      end

      # Unlike FilterConcern#build_search_query, it reads no REST parameters (paging, include,
      # fields, sort): sorting and limit come from the tool arguments instead.
      #
      # CAUTION: a passed saved search is MODIFIED in the process (language, parameters) and stays
      # dirty and unsaved -- exactly as in build_search_query, which works on @stored_filter itself.
      # No dup: `cached` hangs off the id of the persisted record. Anyone rendering a maintained
      # attribute of the endpoint afterwards must therefore read it from the database (see
      # Mcp::EndpointProfile#endpoint), and nobody may save the record afterwards.
      #
      # @return [DataCycleCore::Filter::Search]
      def base_query
        @base_query ||= begin
          filter = @collection.is_a?(DataCycleCore::StoredFilter) ? @collection : DataCycleCore::StoredFilter.new
          filter.language = @language
          filter.apply_user_filter(@current_user, { scope: user_filter_scope, forced_only: true })
          filter.cached.apply(watch_list:) { |search| search.watch_list_id(watch_list&.id) }
        end
      end

      private

      def watch_list
        @collection if @collection.is_a?(DataCycleCore::WatchList)
      end

      # The scope WatchListsController#show applies to a watch list's page, the dashboard's otherwise.
      def user_filter_scope
        watch_list ? 'watch_list' : 'backend'
      end
    end
  end
end
