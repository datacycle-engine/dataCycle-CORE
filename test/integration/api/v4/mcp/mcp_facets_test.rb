# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Api
    module V4
      module Mcp
        # Functional tests for list_facets and facet_values on the endpoint mount: which trees an
        # endpoint offers, and which concepts of a tree it counts, in which shape and how many.
        class McpFacetsTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
          include DataCycleCore::McpEndpointTestHelper

          test 'list_facets lists the concept scheme linked to the endpoint' do
            result = call_tool('list_facets', {})

            assert_includes result['schemes'].pluck('id'), @concept_scheme.id
          end

          test 'list_facets derives facets from the result set when no concept scheme is configured' do
            # An endpoint without curated concept_schemes: list_facets has to derive the trees that
            # actually occur in the results (rather than an empty list), so facet_values is usable
            # afterwards. @content1 carries @concept from @concept_scheme.
            unconfigured_endpoint = DataCycleCore::StoredFilter.create!(
              name: 'mcp tools test unconfigured',
              user_id: @creator.id,
              api: true,
              parameters: [{ 'c' => 'd', 't' => 'template_names', 'v' => ['Artikel'] }]
            )

            result = call_tool('list_facets', {}, endpoint_id: unconfigured_endpoint.id)

            assert_includes result['schemes'].pluck('id'), @concept_scheme.id
          end

          test 'list_facets and facet_values deliver the tree description, and omit the field for undescribed trees' do
            # The tree name alone does not tell a client which dimension it represents -- the
            # description maintained on the tree is the only channel for that. Both are tested: that
            # it arrives, and that a tree WITHOUT one omits the field (rather than carrying it empty),
            # because only that keeps "not described" distinguishable from "empty".
            undescribed = call_tool('list_facets', {})['schemes'].detect { |s| s['id'] == @concept_scheme.id }

            assert_not undescribed.key?('description'), 'an undescribed tree must not carry a description field'
            assert_not call_tool('facet_values', { 'classification_tree_label_id' => @concept_scheme.id }).key?('description')

            description = 'Freie Verschlagwortung, flache Liste -- keine Sachkategorie.'
            DataCycleCore::ConceptScheme.find(@concept_scheme.id).update!(description_i18n: { I18n.default_locale.to_s => description })

            described = call_tool('list_facets', {})['schemes'].detect { |s| s['id'] == @concept_scheme.id }

            assert_equal description, described['description']
            assert_equal description, call_tool('facet_values', { 'classification_tree_label_id' => @concept_scheme.id })['description']
          end

          test 'list_facets and facet_values report the measured tree metrics instead of prose' do
            # The metrics replace the numbers that until then were written into the curated
            # definition as prose and went stale with every import (see Mcp::ConceptSchemeMetrics).
            # What is tested above all is the SEPARATION of the two measurements: concept_count is
            # structure and therefore instance-wide, thing_count is the occupancy IN the endpoint.
            # Were both to come from the same scope, "the tree has N concepts" would no longer be
            # distinguishable from "N categories are occupied in the endpoint" -- and precisely that
            # confusion produces the plausible but wrong number.
            scheme = call_tool('list_facets', {})['schemes'].detect { |s| s['id'] == @concept_scheme.id }

            assert_equal @concept_scheme.concepts.count, scheme['concept_count']
            assert_equal 1, scheme['thing_count'], 'only @content1 carries @concept, @content2 does not'
            assert_operator scheme['depth'], :>=, 1

            values = call_tool('facet_values', { 'classification_tree_label_id' => @concept_scheme.id })

            assert_equal @concept_scheme.name, values['name']
            assert_equal scheme['concept_count'], values['concept_count']
            assert_equal scheme['thing_count'], values['thing_count']
            # Beside the values list the tree id would read as the id of a value, and the caller has
            # just passed it itself.
            assert_not values.key?('id')
          end

          test 'facet_values returns the real content count for the tagged alias' do
            result = call_tool('facet_values', { 'classification_tree_label_id' => @concept_scheme.id })

            entry = result['values'].find { |v| v['id'] == @concept.id }

            assert_equal 1, entry['thing_count_with_subtree']
          end

          # The tree's thing_count stands beside live counts per concept: reused from an earlier call,
          # it would trail its own values after an import.
          test 'facet_values counts the tree afresh, in step with its values' do
            call_tool('facet_values', { 'classification_tree_label_id' => @concept_scheme.id })
            create_content('Artikel', { name: 'MCP Test Gamma', tags: [@concept.id] }, @creator)

            result = call_tool('facet_values', { 'classification_tree_label_id' => @concept_scheme.id })

            assert_equal 2, result['thing_count']
            assert_equal 2, result['values'].find { |v| v['id'] == @concept.id }['thing_count_with_subtree']
          end

          test 'facet_values hides empty concepts by default and includes them at min_count_with_subtree 0' do
            # An endpoint occupies fully seeded trees (e.g. Administrative Einheiten, >15,000
            # concepts) only to a fraction. With a default of 0 the productive selection drowned in a
            # full-dump list; the default of 1 makes "does not occur in the endpoint" evaluable.
            empty_concept = @concept_scheme.concepts.where.not(id: @concept.id).first
            skip 'tree needs a second, unused alias' if empty_concept.blank?

            default_ids = call_tool('facet_values', { 'classification_tree_label_id' => @concept_scheme.id })['values'].pluck('id')

            assert_includes default_ids, @concept.id
            assert_not_includes default_ids, empty_concept.id

            with_empty_ids = call_tool('facet_values', { 'classification_tree_label_id' => @concept_scheme.id, 'min_count_with_subtree' => 0 })['values'].pluck('id')

            assert_includes with_empty_ids, empty_concept.id
          end

          test 'facet_values exposes the tree structure, so a grouping node is distinguishable from its children' do
            # Rendered flat, parent and child nodes look equal in rank and a client cannot tell that a
            # filter on the parent pulls the whole subtree along. That is exactly where hit counts
            # diverge for the same question (Wandern vs. Bergsteigen).
            child = @concept_scheme.create_concept('MCP Structure Parent', 'MCP Structure Child')
            parent = child.parent
            create_content('Artikel', { name: 'MCP Structure Content', tags: [child.id] }, @creator)

            values = call_tool('facet_values', { 'classification_tree_label_id' => @concept_scheme.id })['values'].index_by { |v| v['id'] }

            assert_equal parent.id, values.dig(child.id, 'parent_id')
            assert values.dig(child.id, 'is_leaf')

            assert_nil values.dig(parent.id, 'parent_id')
            assert_not values.dig(parent.id, 'is_leaf')
            # A pure grouping node: it counts over the subtree and carries no content itself.
            assert_equal 1, values.dig(parent.id, 'thing_count_with_subtree')
            assert_equal 0, values.dig(parent.id, 'thing_count_without_subtree')
          end

          # Five contents put the pair above every other concept of the class's shared transaction. At
          # limit 1 only the tie between them decides, and it goes to the parent, which comes first in
          # tree order: the child alone would stand in values without its parent.
          test 'facet_values cut at limit keeps the concepts with the most contents, in tree order, and says so' do
            child = @concept_scheme.create_concept('MCP Limit Parent', 'MCP Limit Child')
            5.times { |index| create_content('Artikel', { name: "MCP Limit Content #{index}", tags: [child.id] }, @creator) }

            envelope = call_tool_envelope('facet_values', { 'classification_tree_label_id' => @concept_scheme.id, 'limit' => 2 })

            assert_equal [child.parent.id, child.id], envelope.dig('data', 'values').pluck('id')
            assert envelope.dig('data', 'values_truncated')
            assert_operator envelope.dig('data', 'value_count'), :>, 2
            assert_includes envelope['warnings'].join, 'resolve_concepts'
            assert_equal [child.parent.id], call_tool('facet_values', { 'classification_tree_label_id' => @concept_scheme.id, 'limit' => 1 })['values'].pluck('id')
          end
        end
      end
    end
  end
end
