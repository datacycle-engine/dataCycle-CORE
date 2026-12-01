# frozen_string_literal: true

module DataCycleCore
  module StoredFilterExtensions
    # The filter an APIv4 render runs the linked contents it shows through: the endpoint's own linked
    # stored filter, narrowed by the user's api_linked user filters (e.g. one hiding closed-data
    # contents).
    module ApiLinkedFilter
      extend ActiveSupport::Concern

      class_methods do
        # @param user [DataCycleCore::User, nil] the caller
        # @param collection [DataCycleCore::Collection, nil] the endpoint the render runs under
        # @param content_id [String, nil] the content rendered without an endpoint: without a
        #   collection, the request scoped filter takes its id from that content
        # @return [DataCycleCore::Collection, nil] nil when neither the endpoint nor the user
        #   restricts the linked contents
        def linked_filter_for_api(user:, collection: nil, content_id: nil)
          user_linked_filters = user&.user_filters('api_linked')

          return unless collection&.linked_stored_filter_id.present? || user_linked_filters.present?

          linked_filter = collection&.linked_stored_filter

          return linked_filter if user_linked_filters.blank?

          unique_key = DataCycleCore::UuidService.generate(collection&.id || content_id, "#{user_linked_filters.join(',')}/#{user.id}")
          linked_filter ||= new(id: unique_key)
          linked_filter.apply_user_filter(user, { scope: 'api_linked' })
        end
      end

      # What an api cache key names this filter by where it restricts the linked contents a render
      # shows. A rendered content is cached for a year, linked contents included, so a key naming the
      # filter by its id alone kept serving the linked contents of before an edit until the content
      # itself changed (#53458). This one changes with an edit of the filter or of a collection it
      # takes in, and with a rebuild of their result caches, and differs between users whose filters
      # resolve differently.
      #
      # Memoized: a render asks once per linked content, and the instance lives for one request or
      # one JSON-LD export run.
      #
      # @return [String]
      def linked_contents_cache_key
        @linked_contents_cache_key ||= "#{id}/#{Digest::MD5.hexdigest(selection_state.to_json)}"
      end

      private

      # What decides the selection: this filter's updated_at, cache_updated_at and parameters as resolved
      # for the user, and the same three of every collection they take in (union_filter_ids,
      # watch_list_ids, ...), transitively. Parameters count on their own: apply_user_filter and a host's
      # User#default_filter change them per user in memory, and Collection.remove_concept_id_from_parameters
      # rewrites them in SQL without moving updated_at. cache_updated_at counts because a filter with a
      # valid result cache selects from it and ignores its parameters (Cachable#cached_result?): an edit
      # takes effect only with the next rebuild, which moves nothing else. Without a cache it stays nil.
      def selection_state
        filters = parameters_with_user_filters
        referenced_ids = referenced_ids_nested(types: References::COLLECTION_REFERENCE_FILTER_TYPES, from: filters).to_a
        referenced = referenced_ids.empty? ? [] : DataCycleCore::Collection.where(id: referenced_ids).order(:id).pluck(:id, :updated_at, :cache_updated_at, :parameters)

        [updated_at, cache_updated_at, cache_relevant_parameters(filters), referenced]
      end
    end
  end
end
