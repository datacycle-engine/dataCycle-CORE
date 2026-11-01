# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Api
    module V4
      module Mcp
        # Functional tests for what search_contents reports beside its hits: applied_filters, explain
        # and the envelope warnings.
        class McpSearchContentsAppliedFiltersTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
          include DataCycleCore::McpEndpointTestHelper

          test 'search_contents reports the resolved filter including the concepts pulled in by the subtree' do
            # Without applied_filters a hit count is not verifiable: that the filter on the parent
            # includes the child too stands nowhere else in the response.
            child = @concept_scheme.create_concept('MCP Applied Parent', 'MCP Applied Child')
            parent = child.parent
            create_content('Artikel', { name: 'MCP Applied Content', tags: [child.id] }, @creator)

            result = call_tool('search_contents', { 'classification_alias_id_groups' => [[parent.id]] })
            group = result.dig('applied_filters', 'classification_groups', 0)

            assert_equal [parent.id], group['concepts'].pluck('id')
            assert_equal 'MCP Applied Parent', group.dig('concepts', 0, 'name')
            assert group['include_subtree']
            assert_includes group['subtree_concepts'].pluck('id'), child.id
            assert_equal 1, group['subtree_concept_count']
            assert_not group['subtree_concepts_truncated']
          end

          test 'search_contents applied_filters omits the subtree concepts when include_subtree is false' do
            child = @concept_scheme.create_concept('MCP Exact Parent', 'MCP Exact Child')
            parent = child.parent

            result = call_tool('search_contents', { 'classification_alias_ids' => [parent.id], 'include_subtree' => false })
            group = result.dig('applied_filters', 'classification_groups', 0)

            assert_not group['include_subtree']
            assert_nil group['subtree_concepts']
          end

          test 'search_contents applied_filters names ids that resolve to no concept instead of filtering silently' do
            # A UUID without a concept (typically a classification id instead of an alias id) filters
            # nothing. Without feedback the result looks like a validly filtered one.
            unknown_id = SecureRandom.uuid

            envelope = call_tool_envelope('search_contents', { 'classification_alias_ids' => [unknown_id] })
            group = envelope.dig('data', 'applied_filters', 'classification_groups', 0)

            assert_equal [unknown_id], group['unresolved_ids']
            assert_empty group['concepts']
            # The per-group entry says WHICH condition lost the id; the envelope warning is what a
            # client sees without digging for it, and names the id so the two can be matched up.
            assert_includes envelope['warnings'].to_a.join(' '), unknown_id
          end

          test 'search_contents warns nothing when every passed concept resolves' do
            envelope = call_tool_envelope('search_contents', {})

            assert_not envelope.key?('warnings'), "a call without warnings must omit the key, was: #{envelope['warnings'].inspect}"
          end

          test 'search_contents applied_filters carries the unit of a numeric attribute filter' do
            # The same unit list_attributes reports -- so the number in the filter ("max: 15000")
            # stays interpretable in the response and is not read as km.
            video_endpoint = DataCycleCore::StoredFilter.create!(
              name: 'mcp applied filters unit test',
              user_id: @creator.id,
              api: true,
              parameters: [{ 'c' => 'd', 't' => 'template_names', 'v' => ['Video'] }]
            )
            # The endpoint has to ACTUALLY contain the type: the attribute discovery derives its
            # template list from the contents, not from the filter definition. Without this video the
            # result space was empty, the discovery ran instance-wide, and "width" was resolved from
            # an arbitrary template -- sometimes pixel (Video/Bild/PDF), sometimes metre (the Product
            # mixin), depending on the database's row order.
            create_content('Video', { name: 'MCP Unit Test Video' }, @creator)

            result = call_tool(
              'search_contents',
              { 'attributes' => [{ 'attribute' => 'width', 'in' => { 'max' => 1920 } }] },
              endpoint_id: video_endpoint.id
            )
            entry = result.dig('applied_filters', 'attributes', 0)

            assert_equal 'width', entry['attribute']
            assert_equal 'pixel', entry['unit']
            assert_equal({ 'max' => 1920 }, entry['in'])
          end

          test 'search_contents explain reports the count after every filter step, so a divergence is localizable' do
            # applied_filters shows WHAT was filtered; explain shows HOW MUCH each condition removes.
            # Without it a differing hit count is visible only as an overall result and the cause has
            # to be hunted by recomputing individual variants.
            second_concept = @concept_scheme.concepts.where.not(id: @concept.id).first
            skip 'tree needs a second alias' if second_concept.blank?

            create_content('Artikel', { name: 'MCP Explain Both', tags: [@concept.id, second_concept.id] }, @creator)
            create_content('Artikel', { name: 'MCP Explain First', tags: [@concept.id] }, @creator)

            result = call_tool('search_contents', {
              'classification_alias_id_groups' => [[@concept.id], [second_concept.id]],
              'explain' => true
            })
            steps = result.dig('applied_filters', 'explain')

            assert_equal 'endpoint', steps.first['filter']
            assert_equal ['classification_group'], steps.drop(1).pluck('filter').uniq
            assert_equal ['1/2', '2/2'], steps.drop(1).pluck('detail')
            # Cumulative and monotonically decreasing: every step can only take away.
            assert_equal steps.pluck('count').sort.reverse, steps.pluck('count')
            # The last step matches the reported total.
            assert_equal result['count'], steps.last['count']
            assert_operator steps.first['count'], :>, steps.last['count']
          end

          test 'search_contents omits explain unless it was requested' do
            # Diagnostics must not make every search more expensive -- every step costs its own COUNT.
            result = call_tool('search_contents', { 'classification_alias_ids' => [@concept.id] })

            assert_not result['applied_filters'].key?('explain')
          end

          test 'search_contents omits applied_filters keys for filters that were not passed' do
            # applied_filters must not claim that filtering happened: a call without facets has no
            # classification_groups.
            result = call_tool('search_contents', { 'query' => 'Alpha' })

            assert_equal 'Alpha', result.dig('applied_filters', 'query')
            assert_not result['applied_filters'].key?('classification_groups')
            assert_not result['applied_filters'].key?('attributes')
          end
        end
      end
    end
  end
end
