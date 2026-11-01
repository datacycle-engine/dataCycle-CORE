# frozen_string_literal: true

module DataCycleCore
  module Mcp
    module Tools
      # The detail dimensions of the result space in full (Mcp::ContentDetails): beside the measured
      # count, the templates and api_names declaring each and the tools hanging off it -- the lists
      # describe_endpoint leaves out of its profile (Mcp::EndpointProfile::LIST_KEYS).
      #
      # A tool of its own because only a follow-up question needs them (which templates carry
      # schedules, under which api_name a content links its images), while describe_endpoint is the
      # call every conversation starts with. Read from that call's measurement, so it measures
      # nothing anew.
      class ListDetails < Base
        self.tool_name = 'list_details'

        input_schema do |locale|
          {
            type: 'object',
            properties: {
              detail: {
                type: 'string',
                enum: DataCycleCore::Mcp::ContentDetails::DETAILS.map(&:to_s),
                description: argument_description('detail', locale:)
              }
            }
          }
        end

        # Returns { details: [...] }, every declared dimension or only the one asked for. Its tools are
        # those this mount serves: a catalogue tool missing from its tools/list would answer the
        # client calling it with "Method not found".
        def call(arguments:, context:)
          details = report_measured_at { DataCycleCore::Mcp::EndpointProfile.measure(context[:base_query])[:details] }
          details = details.select { |entry| entry[:detail] == arguments[:detail] } if arguments[:detail].present?

          { details: details.map { |entry| entry.merge(tools: entry[:tools] & Array.wrap(context[:tool_names])) } }
        end
      end
    end
  end
end
