# frozen_string_literal: true

module DataCycleCore
  # The fixture the endpoint mount's tool suites share: an Artikel endpoint holding two articles,
  # @content1 tagged with @concept from the Tags scheme and @content2 untagged. McpTestHelper's
  # tools/call helpers post to that endpoint as @creator.
  module McpEndpointTestHelper
    extend ActiveSupport::Concern

    include DataCycleCore::McpTestHelper

    included do
      before(:all) do
        DataCycleCore::Thing.delete_all

        @creator = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
        @creator.update!(access_token: SecureRandom.hex) if @creator.access_token.blank?

        @concept_scheme = DataCycleCore::ConceptScheme.find_by(name: 'Tags')
        @concept = @concept_scheme.concepts.first

        @content1 = create_content('Artikel', { name: 'MCP Test Alpha', tags: [@concept.id] }, @creator)
        @content2 = create_content('Artikel', { name: 'MCP Test Beta' }, @creator)

        @endpoint = DataCycleCore::StoredFilter.create!(
          name: 'mcp tools test',
          user_id: @creator.id,
          api: true,
          concept_scheme_ids: [@concept_scheme.id],
          parameters: [{ 'c' => 'd', 't' => 'template_names', 'v' => ['Artikel'] }]
        )
      end
    end

    private

    def mcp_token
      @creator.access_token
    end

    def mcp_endpoint_id
      @endpoint.id
    end
  end
end
