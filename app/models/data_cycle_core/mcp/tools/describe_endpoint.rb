# frozen_string_literal: true

module DataCycleCore
  module Mcp
    module Tools
      # The profile of an endpoint: content volume, templates, how many contents carry each detail
      # dimension (geodata, elevation data, schedules, images, time series, classifications,
      # filterable attributes, relations) and, per tool, a verdict on whether it answers anything
      # here (Mcp::EndpointProfile). Which templates declare a dimension is list_details' answer.
      #
      # ONE tool for all endpoints, with endpoint_id as an argument, rather than one per endpoint:
      # the answer is measured entirely from the respective result space, so there is nothing
      # endpoint-specific to program. A tool per endpoint would instead mean that every newly
      # created endpoint (a record, not code) would stand there without a description -- and a
      # client would get a tool list that grows with the number of endpoints.
      #
      # Without an argument the tool describes the result space of its own mount. That is the common
      # case on the endpoint mount, where a client cannot name its endpoint at all: it knows only
      # the URL it is connected under.
      #
      # That call also returns the server instructions, instance notes included: a client that drops
      # the initialize result (Open WebUI v0.11) sees them nowhere else, so the description asks for
      # this call first.
      class DescribeEndpoint < Base
        self.tool_name = 'describe_endpoint'

        input_schema do |locale|
          {
            type: 'object',
            properties: {
              endpoint_id: {
                type: 'string',
                format: 'uuid',
                description: argument_description('endpoint_id', locale:)
              }
            }
          }
        end

        # Returns the profile of the described endpoint (see Mcp::EndpointProfile#call), led by the
        # server instructions when it is this mount's own.
        def call(arguments:, context:)
          collection, base_query, queryable_here = scope_for(arguments[:endpoint_id], context)

          profile = report_measured_at do
            DataCycleCore::Mcp::EndpointProfile.new(
              collection:,
              base_query:,
              tool_names: Array.wrap(context[:tool_names]),
              queryable_here:,
              locale: context[:locale] || I18n.default_locale
            ).call
          end

          queryable_here ? { instructions: context[:instructions], **profile }.compact : profile
        end

        private

        # Without an endpoint_id (or with that of its own mount) the result space the server
        # already carries is used -- NOT a second, freshly built one: on the endpoint mount
        # base_query carries the controller's language and filter decisions
        # (Api::V4::McpController), and a filter rebuilt here would differ in exactly the numbers
        # reported beside it as the mount's profile.
        #
        # With a foreign endpoint_id, the gate of the endpoint mount (Api::V4::McpController): only
        # what the user would be allowed to query there is describable. An unknown endpoint, or one
        # the user may not open, raises RecordNotFound and becomes an error response
        # (Mcp::ErrorMapper) -- not, silently, the profile of its own mount, which would look like an
        # answer to the question asked.
        def scope_for(endpoint_id, context)
          own = context[:collection]
          return [own, context[:base_query], true] if endpoint_id.blank? || endpoint_id == own&.id

          endpoint = DataCycleCore::Collection.by_id_or_slug(endpoint_id).first!
          raise ActiveRecord::RecordNotFound unless context[:ability].can?(:show, endpoint)

          [endpoint, DataCycleCore::Mcp::BackendScope.new(current_user: context[:current_user], collection: endpoint).base_query, false]
        end
      end
    end
  end
end
