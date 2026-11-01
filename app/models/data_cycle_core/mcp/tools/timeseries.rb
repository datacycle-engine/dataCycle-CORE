# frozen_string_literal: true

module DataCycleCore
  module Mcp
    module Tools
      # Returns the time-series history of an attribute for a content via
      # ApiRenderer::TimeseriesRenderer.
      class Timeseries < Base
        self.tool_name = 'timeseries'
        # time keeps the OpenAPI shape but not its text, whose example is the REST query string
        # (time[in][min]=...) where a tool takes a JSON object.
        input_schema do |locale|
          {
            type: 'object',
            properties: {
              id: openapi_property('getEndpointTimeseries', 'content_id', locale:),
              attribute: openapi_property('getEndpointTimeseries', 'timeseries', locale:, extra: argument_description('attribute', locale:)),
              group_by: openapi_property('getEndpointTimeseries', 'groupBy', locale:),
              time: openapi_property('getEndpointTimeseries', 'time', locale:).merge(description: argument_description('time', locale:))
            },
            required: ['id', 'attribute']
          }
        end

        # Renders the time series for the content referenced by id as a hash.
        def call(arguments:, context:)
          content = context[:base_query].query.find(arguments[:id])

          renderer = DataCycleCore::ApiRenderer::TimeseriesRenderer.new(
            content:,
            timeseries: arguments[:attribute],
            group_by: arguments[:group_by],
            time: arguments[:time],
            data_format: 'object'
          )

          rendered_hash(renderer.render(:json))
        end
      end
    end
  end
end
