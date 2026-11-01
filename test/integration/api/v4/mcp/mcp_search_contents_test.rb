# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Api
    module V4
      module Mcp
        # Functional tests for search_contents on the endpoint mount: which contents a filter returns
        # and counts, and which arguments it rejects.
        class McpSearchContentsTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
          include DataCycleCore::McpEndpointTestHelper

          test 'search_contents finds real content by query' do
            result = call_tool('search_contents', { 'query' => 'Alpha' })

            assert_equal 1, result['count']
            assert_equal @content1.id, result.dig('items', 0, 'id')
            assert_equal "http://localhost:3000/things/#{@content1.id}", result.dig('items', 0, 'backend_url')
          end

          test 'search_contents count reflects the true total, not the limit-capped page size' do
            # The setup has 2 articles (@content1/@content2). With limit=1 count still has to be 2
            # (the real total) and returned/items only 1 -- otherwise the value is no good for
            # counting.
            result = call_tool('search_contents', { 'limit' => 1 })

            assert_equal 2, result['count']
            assert_equal 1, result['returned']
            assert_equal 1, result['items'].size
          end

          test 'search_contents loads hits that fit into limit without a LIMIT query' do
            result = nil

            assert_no_queries_match(/FROM "things" .* LIMIT/) do
              result = call_tool('search_contents', {})
            end

            assert_equal 2, result['count']
            assert_equal 2, result['items'].size
          end

          test 'search_contents reads the template names off the template counts list_templates measured' do
            call_tool('list_templates', {})

            assert_no_queries_match(/(DISTINCT|GROUP BY) "things"."template_name"/) { call_tool('search_contents', {}) }
          end

          test 'search_contents count is locale-independent: content without a default-locale translation still counts' do
            # Regression: the endpoint MCP is entity-centric, so the count has to cover the WHOLE
            # endpoint. Before the fix, base_query scoped to the default locale (de) -> contents
            # without a de translation were missing from the count. An en-only article therefore has
            # to lift the total from 2 to 3 (McpController#create sets language 'all' -> no locale
            # filter).
            I18n.with_locale(:en) do
              create_content('Artikel', { name: 'MCP English Only' }, @creator)
            end

            result = call_tool('search_contents', {})

            assert_equal 3, result['count']
          end

          test 'search_contents filters by a structured attribute condition instead of full-text' do
            match = create_content('Artikel', { name: 'MCP Attr Match', alternative_headline: 'ZzMarkerZz' }, @creator)
            create_content('Artikel', { name: 'MCP Attr NoMatch', alternative_headline: 'nothing here' }, @creator)

            result = call_tool('search_contents', { 'attributes' => [{ 'attribute' => 'alternativeHeadline', 'in' => { 'like' => 'ZzMarkerZz' } }] })

            assert_equal [match.id], result['items'].pluck('id')
            assert_equal 1, result['count']
          end

          test 'search_contents filters by positive and negative classification facets' do
            # @content1 carries @concept, @content2 does not.
            include_result = call_tool('search_contents', { 'classification_alias_ids' => [@concept.id] })

            assert_equal [@content1.id], include_result['items'].pluck('id')

            exclude_result = call_tool('search_contents', { 'exclude_classification_alias_ids' => [@concept.id] })
            exclude_ids = exclude_result['items'].pluck('id')

            assert_includes exclude_ids, @content2.id
            assert_not_includes exclude_ids, @content1.id
          end

          test 'search_contents ANDs classification_alias_id_groups and ORs within a group' do
            # A shared classification_alias_ids list is OR-combined and cannot express "condition A
            # AND condition B" -- it returns more hits instead of fewer. That is exactly what requests
            # like "difficulty medium AND region X AND category hiking" failed on.
            second_concept = @concept_scheme.concepts.where.not(id: @concept.id).first
            skip 'tree needs a second alias' if second_concept.blank?

            first_only = create_content('Artikel', { name: 'MCP Group First', tags: [@concept.id] }, @creator)
            second_only = create_content('Artikel', { name: 'MCP Group Second', tags: [second_concept.id] }, @creator)
            both = create_content('Artikel', { name: 'MCP Group Both', tags: [@concept.id, second_concept.id] }, @creator)

            or_ids = call_tool('search_contents', { 'classification_alias_ids' => [@concept.id, second_concept.id] })['items'].pluck('id')

            assert_includes or_ids, first_only.id
            assert_includes or_ids, second_only.id
            assert_includes or_ids, both.id

            and_ids = call_tool('search_contents', { 'classification_alias_id_groups' => [[@concept.id], [second_concept.id]] })['items'].pluck('id')

            assert_includes and_ids, both.id
            assert_not_includes and_ids, first_only.id
            assert_not_includes and_ids, second_only.id
          end

          test 'search_contents treats classification_alias_ids as an additional AND group alongside the groups' do
            second_concept = @concept_scheme.concepts.where.not(id: @concept.id).first
            skip 'tree needs a second alias' if second_concept.blank?

            both = create_content('Artikel', { name: 'MCP Mixed Both', tags: [@concept.id, second_concept.id] }, @creator)
            create_content('Artikel', { name: 'MCP Mixed One', tags: [@concept.id] }, @creator)

            result = call_tool('search_contents', {
              'classification_alias_ids' => [@concept.id],
              'classification_alias_id_groups' => [[second_concept.id]]
            })

            assert_equal [both.id], result['items'].pluck('id')
          end

          test 'search_contents applies the near geo-radius filter when provided' do
            geo_content = create_content('Örtlichkeit', { name: 'MCP Geo Content', location: RGeo::Geographic.spherical_factory(srid: 4326).point(10, 10) }, @creator)
            geo_endpoint = DataCycleCore::StoredFilter.create!(
              name: 'mcp geo test',
              user_id: @creator.id,
              api: true,
              parameters: [{ 'c' => 'd', 't' => 'template_names', 'v' => ['Artikel', 'Örtlichkeit'] }]
            )

            near_result = call_tool('search_contents', { 'near' => { 'lat' => 10, 'lon' => 10, 'radius_km' => 1 } }, endpoint_id: geo_endpoint.id)

            assert_equal [geo_content.id], near_result['items'].pluck('id')

            far_result = call_tool('search_contents', { 'near' => { 'lat' => 50, 'lon' => 50, 'radius_km' => 1 } }, endpoint_id: geo_endpoint.id)

            assert_equal 0, far_result['count']
          end

          test 'search_contents filters by presence/absence of a relation (has_relations/missing_relations)' do
            image = create_content('Bild', { name: 'MCP Test Image' }, @creator)

            with_image = create_content('Artikel', { name: 'MCP Test With Image', image: [image.id] }, @creator)
            without_image = create_content('Artikel', { name: 'MCP Test Without Image' }, @creator)

            has_result = call_tool('search_contents', { 'has_relations' => ['image'] })

            assert_equal [with_image.id], has_result['items'].pluck('id')

            missing_result = call_tool('search_contents', { 'missing_relations' => ['image'] })

            assert_includes missing_result['items'].pluck('id'), without_image.id
            assert_not_includes missing_result['items'].pluck('id'), with_image.id
          end

          test 'search_contents restricts results to the requested template, so another type is not counted in' do
            # The case from practice: a category facet from a tree that classifies several types
            # counts contents of other types along (accommodations on a restaurant question). Without
            # template_names the type could not be narrowed at all.
            shared_concept = @concept_scheme.concepts.first
            article = create_content('Artikel', { name: 'MCP Type Article', tags: [shared_concept.id] }, @creator)
            image = create_content('Bild', { name: 'MCP Type Image', tags: [shared_concept.id] }, @creator)

            mixed_endpoint = DataCycleCore::StoredFilter.create!(
              name: 'mcp template filter test',
              user_id: @creator.id,
              api: true,
              parameters: [{ 'c' => 'd', 't' => 'template_names', 'v' => ['Artikel', 'Bild'] }]
            )

            both = call_tool('search_contents', { 'classification_alias_ids' => [shared_concept.id] }, endpoint_id: mixed_endpoint.id)

            assert_includes both['items'].pluck('id'), article.id
            assert_includes both['items'].pluck('id'), image.id

            only_images = call_tool(
              'search_contents',
              { 'classification_alias_ids' => [shared_concept.id], 'template_names' => ['Bild'] },
              endpoint_id: mixed_endpoint.id
            )

            assert_equal [image.id], only_images['items'].pluck('id')
            assert_equal 1, only_images['count']
            assert_equal ['Bild'], only_images.dig('applied_filters', 'template_names')
          end

          # unresolved_ids (mcp_search_contents_applied_filters_test.rb) covers only the well-formed
          # unknown UUID. The likelier mistake is the concept NAME instead of the id -- that ran all the
          # way into Mcp::FilterDescription's ::uuid[] cast and came back as a
          # PG::InvalidTextRepresentation: an error out of the diagnostics meant to explain precisely
          # that input, and with no hint at the cause. Now Tools::Base.reject_non_uuids! rejects it and
          # the message names the parameter.
          test 'search_contents rejects a concept name passed as a classification alias id' do
            body = call_tool_raw('search_contents', { 'classification_alias_ids' => ['wandern'] })

            assert body.dig('result', 'isError')
            assert_includes body.dig('result', 'content', 0, 'text'), 'classification_alias_ids'
          end

          # Counter-check: the nested group form is validated at the same place -- there the element
          # shape sits one level deeper and would be easy to overlook.
          test 'search_contents rejects a concept name inside a classification alias id group' do
            body = call_tool_raw('search_contents', { 'classification_alias_id_groups' => [['wandern']] })

            assert body.dig('result', 'isError')
            assert_includes body.dig('result', 'content', 0, 'text'), 'classification_alias_id_groups'
          end

          # The case a schema pattern did NOT reject: json_schemer compiles it into a Ruby regexp
          # whose ^/$ are line anchors, so a UUID with a second line appended satisfied "^<uuid>$".
          # String#uuid? anchors with \A/\z.
          test 'search_contents rejects a uuid with a second line appended' do
            body = call_tool_raw('search_contents', { 'classification_alias_ids' => ["#{SecureRandom.uuid}\nwandern"] })

            assert body.dig('result', 'isError')
            assert_includes body.dig('result', 'content', 0, 'text'), 'classification_alias_ids'
          end
        end
      end
    end
  end
end
