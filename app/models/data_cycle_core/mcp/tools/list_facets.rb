# frozen_string_literal: true

module DataCycleCore
  module Mcp
    module Tools
      # Lists the facets (ConceptSchemes) of the endpoint scoped by stored_filter -- the
      # entry point before facet_values needs an id. Which trees those are is decided by
      # Mcp::EndpointFacets (curated or derived from the results) -- shared with resolve_concepts so
      # that both tools see the same section.
      class ListFacets < Base
        self.tool_name = 'list_facets'
        input_schema { { type: 'object', properties: {} } }

        # arguments stays unused: the tool takes no parameters (an empty input_schema).
        # describe_scheme (instead of {id:, name:}) adds the measured metrics and the tree's
        # definition where the instance maintains one -- without them a client sees only the tree
        # name and has to guess the dimension, see Base#describe_scheme. The id alone, without a
        # second copy under facet_values' parameter name: that argument's description names
        # list_facets as its source.
        def call(arguments:, context:) # rubocop:disable Lint/UnusedMethodArgument -- fixed Tool#call interface (Publication#to_mcp_tool)
          facets = DataCycleCore::Mcp::EndpointFacets.new(context)

          report_measured_at { { schemes: facets.schemes.map { |scheme| describe_scheme(scheme, metrics: facets.metrics) } } }
        end
      end
    end
  end
end
