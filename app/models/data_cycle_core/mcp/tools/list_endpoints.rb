# frozen_string_literal: true

module DataCycleCore
  module Mcp
    module Tools
      # Endpoint discovery -- closes the same REST gap as list_facets (there is no GET
      # /api/v4/endpoints), here straight through the model layer rather than through a new REST
      # endpoint (see #4 "tool candidates" of the story). The saved searches and watch lists the
      # backend lists for the user: their own and those shared with them, every one for a super
      # admin, released for the API or not -- the endpoint mount serves each.
      class ListEndpoints < Base
        self.tool_name = 'list_endpoints'
        input_schema do |locale|
          {
            type: 'object',
            properties: {
              search: { type: 'string', description: argument_description('search', locale:) },
              limit: { type: 'integer', minimum: 1, default: 20, description: argument_description('limit', locale:) }
            }
          }
        end

        # Paged because a user can have hundreds of saved searches and watch lists, and all of them
        # would land in the client's context on every call; count tells the client how many more
        # exist.
        #
        # includes(:concept_schemes): the curation is needed for EVERY listed endpoint, and loaded
        # one by one it would be an N+1 on the discovery path.
        def call(arguments:, context:)
          endpoints = listed_in_backend(context[:ability])
          endpoints = arguments[:search].present? ? endpoints.by_id_name_slug_description(arguments[:search]) : endpoints.order(:name)

          {
            count: endpoints.count,
            endpoints: endpoints.limit(limit_from(arguments)).includes(:concept_schemes).map { |endpoint| describe_endpoint(endpoint) }
          }
        end

        private

        # The saved searches StoredFiltersController#saved_searches lists and the watch lists
        # WatchListsController#search offers -- without "Meine Auswahl", which the endpoint mount does
        # not serve (Collection.by_id_or_slug).
        def listed_in_backend(ability)
          saved_searches = DataCycleCore::StoredFilter.accessible_by(ability).named.reorder(nil).select(:id)
          watch_lists = DataCycleCore::WatchList.accessible_by(ability).without_my_selection.reorder(nil).select(:id)

          DataCycleCore::Collection.where(id: saved_searches).or(DataCycleCore::Collection.where(id: watch_lists))
        end

        # Until now this tool returned only id and name. A client landing on the global mount had to
        # guess its endpoint from the name -- and a name like "Touren" does not say whether
        # accommodations sit there too, which language it is maintained in, or which dimensions it
        # can be filtered on. The guess is not recognisably wrong: the client picks a plausible
        # endpoint, gets a plausible number and reports it without reservation.
        #
        # Empty fields are omitted rather than carried empty (compact), so "not maintained" stays
        # distinguishable from "maintained and empty" -- the same convention as for a tree's
        # description in Tools::Base#describe_scheme.
        #
        # NOT included: the content volume and the templates occurring in it. Both can only be
        # answered by RUNNING the respective filter, i.e. one query per listed endpoint on a call
        # that is deliberately the cheap entry point. At the endpoint itself, list_templates and
        # search_contents without a filter answer the same question exactly.
        def describe_endpoint(endpoint)
          {
            id: endpoint.id,
            name: endpoint.name,
            description: DataCycleCore::Utility::Sanitize::String.plain_text(endpoint.description),
            language: endpoint.language.presence,
            # The facet curation CONFIGURED on the endpoint, by name: the ids only serve on that
            # endpoint's own server, whose list_facets names them. A missing key does NOT mean "no
            # facets": Mcp::EndpointFacets then derives them from the trees actually occurring there.
            concept_schemes: endpoint.concept_schemes.map(&:name).presence
          }.compact
        end
      end
    end
  end
end
