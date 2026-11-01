# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class FlatGraphHelperTest < ActionView::TestCase
    include DataCycleCore::FlatGraphHelper

    THING_ID = '05a95ba0-b4b1-4c33-9c9e-0f4e2c9f1a01'

    # Thing.new insists on a template; the collector only reads the id, so instantiate builds the row
    # it comes from without touching the database.
    def thing_double(id = THING_ID)
      DataCycleCore::Thing.instantiate({ 'id' => id })
    end

    test 'flat mode is the presence of the collector, not a property of the include list' do
      assert_not flat_graph?

      @graph_references = DataCycleCore::ApiRenderer::GraphReferences.new

      assert_predicate self, :flat_graph?
    end

    test 'graph_node_reference emits an @id reference and records the item' do
      @graph_references = DataCycleCore::ApiRenderer::GraphReferences.new

      assert_equal({ '@id' => THING_ID }, graph_node_reference(thing_double))
      assert_equal [THING_ID], @graph_references.to_h[:things]
    end

    test 'graph_node_references takes ids without a record, and keeps their order' do
      @graph_references = DataCycleCore::ApiRenderer::GraphReferences.new
      other_id = '05a95ba0-b4b1-4c33-9c9e-0f4e2c9f1a02'

      assert_equal [{ '@id' => other_id }, { '@id' => THING_ID }], graph_node_references(:things, [other_id, THING_ID])
      assert_equal [other_id, THING_ID], @graph_references.to_h[:things]
    end

    test 'graph_node_reference ignores a missing item, as an orphaned concept has no scheme' do
      @graph_references = DataCycleCore::ApiRenderer::GraphReferences.new

      assert_nil graph_node_reference(nil)
      assert_equal({ things: [], concepts: [], schemes: [] }, @graph_references.to_h)
    end
  end
end
