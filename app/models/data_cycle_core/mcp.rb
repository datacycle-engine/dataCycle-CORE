# frozen_string_literal: true

module DataCycleCore
  # MCP layer (Model Context Protocol): servers, tools and resources behind POST /api/mcp
  # (instance-wide) and POST /api/v4/endpoints/:id/mcp (endpoint-scoped) -- setup: docs/mcp/setup.md.
  module Mcp
    # The data scope of MCP queries, NOT an I18n locale. MCP is entity-centric: counts and searches
    # are meant to cover the WHOLE inventory, not only contents translated into the default locale.
    # 'all' switches the locale filter off (StoredFilter#default_query/#cached_query -> locale=nil ->
    # with_locale becomes a no-op; it is EXISTS-based, so nothing is counted twice) and titles still
    # render through the I18n fallback. Both mounts share the value: the same prompt must not report
    # two different totals on the global and the endpoint server because one of them silently scoped
    # to the default locale.
    QUERY_LANGUAGE = ['all'].freeze

    # The page of a content in the backend: the link a client hands its user. It is built on the host
    # the instance's emails link to, not on request.base_url, since Open WebUI calls the mount over
    # the docker network at http://web:3003, a host no browser reaches. dc:entityUrl is no
    # alternative: it is the APIv4 resource, JSON-LD rather than a page.
    #
    # @param content [DataCycleCore::Thing]
    # @return [String] e.g. https://hub.datacycle.cloud/things/0f8c4b1e-...
    def self.backend_url(content)
      DataCycleCore::UrlService.instance.thing_url(content)
    end
  end
end
