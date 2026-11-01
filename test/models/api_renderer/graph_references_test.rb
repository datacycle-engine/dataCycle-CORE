# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module ApiRenderer
    class GraphReferencesTest < DataCycleCore::TestCases::ActiveSupportTestCase
      THING_ID = '9f1b2c3d-0000-4000-8000-000000000001'
      CONCEPT_ID = '9f1b2c3d-0000-4000-8000-000000000002'
      SCHEME_ID = '9f1b2c3d-0000-4000-8000-000000000003'

      def setup
        @references = DataCycleCore::ApiRenderer::GraphReferences.new
      end

      # Thing.new insists on a template; the collector only reads the id, so instantiate builds the row
      # it comes from without touching the database.
      def thing_double(id)
        DataCycleCore::Thing.instantiate({ 'id' => id })
      end

      test 'a fresh collector holds one empty bucket per node type' do
        assert_equal({ things: [], concepts: [], schemes: [] }, @references.to_h)
        assert_equal({ things: [], concepts: [], schemes: [] }, DataCycleCore::ApiRenderer::GraphReferences.empty_buckets)
      end

      test 'it buckets by node type and keeps every id once' do
        @references.add(thing_double(THING_ID))
        @references.add(thing_double(THING_ID))
        @references.add(DataCycleCore::Concept.new(id: CONCEPT_ID))
        @references.add(DataCycleCore::ConceptScheme.new(id: SCHEME_ID))

        assert_equal({ things: [THING_ID], concepts: [CONCEPT_ID], schemes: [SCHEME_ID] }, @references.to_h)
      end

      test 'add_ids records ids whose bucket the caller names, without a record to look at' do
        @references.add_ids(:things, [THING_ID, THING_ID])
        @references.add_ids(:concepts, [CONCEPT_ID])

        assert_equal({ things: [THING_ID], concepts: [CONCEPT_ID], schemes: [] }, @references.to_h)
      end

      test 'add_ids rejects a bucket no wave renders' do
        error = assert_raises(DataCycleCore::ApiRenderer::GraphReferences::UnsupportedNode) { @references.add_ids(:assets, [THING_ID]) }

        assert_includes error.message, 'assets'
      end

      test 'it rejects a node type the export cannot render on its own' do
        # attributes/_asset.jb hands the collector an asset, whose id is an assets row no wave resolves
        error = assert_raises(DataCycleCore::ApiRenderer::GraphReferences::UnsupportedNode) { @references.add(DataCycleCore::Asset.new) }

        assert_includes error.message, 'DataCycleCore::Asset'

        assert_raises(DataCycleCore::ApiRenderer::GraphReferences::UnsupportedNode) { @references.add(DataCycleCore::Schedule.new) }
      end

      test 'a thing history is rejected, since no wave would find it again' do
        # Thing::History descends from Content::Content, not from Thing, and a wave resolves an id
        # through Thing - a History id in the worklist would come back as the live thing of that id.
        assert_raises(DataCycleCore::ApiRenderer::GraphReferences::UnsupportedNode) do
          @references.add(DataCycleCore::Thing::History.instantiate({ 'id' => THING_ID }))
        end
      end
    end
  end
end
