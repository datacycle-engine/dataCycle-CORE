# frozen_string_literal: true

module DataCycleCore
  module StoredFilterExtensions
    # The filter an APIv4 render runs the linked contents it shows through: the endpoint's own linked
    # stored filter, narrowed by the user's api_linked user filters (e.g. one hiding closed-data
    # contents). A model method rather than a controller one, so the MCP renders a content under the
    # same rule as the REST API (Mcp::ContentPayload).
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
    end
  end
end
