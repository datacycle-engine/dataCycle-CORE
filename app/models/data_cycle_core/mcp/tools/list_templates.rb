# frozen_string_literal: true

module DataCycleCore
  module Mcp
    module Tools
      # Lists the content templates occurring in the endpoint together with their schema.org types
      # and counts -- the discovery for search_contents' template_names filter, analogous to
      # list_facets/facet_values for classifications and list_attributes for attributes.
      #
      # Without this list the type of a content is a blind guess: a client asked for restaurants
      # cannot see whether a template carries FoodEstablishment at all or whether gastronomy is
      # modelled as a more general type plus a category. The schema types and the count beside them
      # make exactly that visible instead of leaving it a silent false assumption.
      class ListTemplates < Base
        self.tool_name = 'list_templates'

        input_schema do
          { type: 'object', properties: {} }
        end

        # Returns the endpoint's templates as { templates: [{ template_name:, schema_types:, count: }] }.
        # The counting lives in Mcp::TemplateCounts, because describe_endpoint carries the same list
        # as part of its profile -- two formulations would give the same client two lists.
        #
        # arguments stays unused: the tool takes no parameters (an empty input_schema).
        def call(arguments:, context:) # rubocop:disable Lint/UnusedMethodArgument -- fixed Tool#call interface (Publication#to_mcp_tool)
          report_measured_at { { templates: DataCycleCore::Mcp::TemplateCounts.call(context[:base_query]) } }
        end
      end
    end
  end
end
