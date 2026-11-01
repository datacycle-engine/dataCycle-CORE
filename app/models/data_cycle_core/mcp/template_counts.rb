# frozen_string_literal: true

module DataCycleCore
  module Mcp
    # The templates occurring in the result space together with their counts -- one formulation for
    # Tools::ListTemplates and Mcp::EndpointProfile, which answer the same question, and the source
    # of Tools::Base#scope_template_names.
    #
    # Written out twice they would drift apart at the next change (ordering, result space), and a
    # client would get a different list for the same question depending on the tool -- the same
    # argument as Mcp::EndpointFacets makes for the facets.
    module TemplateCounts
      module_function

      # Descending by count: the endpoint's load-bearing types come first, relation targets with a
      # handful of contents last. Ties break by name so the order is stable.
      #
      # schema_types beside the name, because template names are the instance's own ("Unterkunft",
      # "Gastronomischer Betrieb") while a client thinks in schema.org types: with LodgingBusiness
      # and FoodEstablishment it maps "hotels" or "restaurants" on any instance.
      #
      # A Mcp::Measurement: every search_contents call reads the names, and the count is a pass over
      # the result space, ~140 ms instance-wide on a copy of hub.datacycle.cloud.
      #
      # @param base_query [DataCycleCore::Filter::Search] result space of the mount
      # @return [Array<Hash>] [{ template_name:, schema_types:, count: }], descending by count
      def call(base_query)
        DataCycleCore::Mcp::Measurement.cached('template_counts', base_query.query.to_sql) do
          counts = base_query.query.reorder(nil).group(:template_name).count
          schema_types = DataCycleCore::ThingTemplate.where(template_name: counts.keys).pluck(:template_name, :api_schema_types).to_h

          counts
            .sort_by { |template_name, count| [-count, template_name.to_s] }
            .map { |template_name, count| { template_name:, schema_types: published_types(template_name, schema_types[template_name]), count: }.compact }
        end
      end

      # Without dataCycle's own dcls:<template name>, which only repeats the name beside it, and none
      # at all for a template named after one of its schema.org types: "LodgingBusiness" already says
      # what a client maps onto it, and its ancestors follow from schema.org. Any other name keeps the
      # list: schema.org knows no "Webpage" (only WebPage), so only the list says it is a
      # CreativeWork, and only MountainArea's says that an alps:MountainArea is a SkiResort.
      def published_types(template_name, api_schema_types)
        types = Array.wrap(api_schema_types).reject { |type| type.start_with?('dcls:') }
        types.presence unless types.include?(template_name) && DataCycleCore::Rdf::Terms.schema_class?(template_name)
      end
    end
  end
end
