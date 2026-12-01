# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Redmine #52535: a merge has to get past every mapping between the two trees - the broader link
  # wins and the redundant mapping goes, since index_concept_links_on_parent_id_and_child_id allows
  # one link per pair - and must never lose the source's descendants or close a cycle. Exercised
  # against both collected_concept_contents generators.
  module ConceptGraphMergeTests
    extend ActiveSupport::Concern

    included do
      test 'merge succeeds when the source maps a child of the target' do
        scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Merge #{SecureRandom.hex(4)}")
        target = scheme.create_concept('T')
        target_child = scheme.create_concept('T', 'TC')
        source = scheme.create_concept('S')
        create_mapping(source, target_child)

        source.merge_with_children(target)

        assert_not DataCycleCore::Concept.exists?(source.id)
        assert_equal [[target.id, 'broader']], links_to(target_child)
      end

      test 'merge succeeds when the parent of the target maps the source' do
        scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Merge #{SecureRandom.hex(4)}")
        parent = scheme.create_concept('P')
        target = scheme.create_concept('P', 'T')
        source = scheme.create_concept('S')
        create_mapping(parent, source)

        source.merge_with_children(target)

        assert_not DataCycleCore::Concept.exists?(source.id)
        assert_equal [[parent.id, 'broader']], links_to(target)
      end

      test 'merge succeeds when the target maps a child of the source' do
        scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Merge #{SecureRandom.hex(4)}")
        target = scheme.create_concept('T')
        source = scheme.create_concept('S')
        source_child = scheme.create_concept('S', 'SC')
        create_mapping(target, source_child)

        source.merge_with_children(target)

        assert_not DataCycleCore::Concept.exists?(source.id)
        assert_equal [[target.id, 'broader']], links_to(source_child)
      end

      test 'merge_with hands the children of the source to the target' do
        scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Merge #{SecureRandom.hex(4)}")
        source = scheme.create_concept('S')
        child = scheme.create_concept('S', 'SC')
        target = scheme.create_concept('T')
        thing = create_content('POI', { name: "Graph Merge #{SecureRandom.hex(4)}", universal_classifications: [child.id] })

        source.merge_with(target)

        assert_not DataCycleCore::Concept.exists?(source.id)
        assert_equal [[target.id, 'broader']], links_to(child)
        assert_equal(
          { child.id => 'direct', target.id => 'broader' },
          DataCycleCore::CollectedConceptContent.where(thing_id: thing.id, relation: 'universal_classifications').pluck(:concept_id, :link_type).to_h
        )
      end

      test 'merging with destroy_children keeps the contents of every descendant' do
        scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Merge #{SecureRandom.hex(4)}")
        source = scheme.create_concept('S')
        middle = scheme.create_concept('S', 'M')
        leaf = scheme.create_concept('S', 'M', 'L')
        target = scheme.create_concept('T')
        thing = create_content('POI', { name: "Graph Merge #{SecureRandom.hex(4)}", universal_classifications: [leaf.id] })

        source.merge_with_children(target, destroy_children: true)

        assert_empty DataCycleCore::Concept.where(id: [source.id, middle.id, leaf.id])
        assert_equal [target.id], thing.concept_contents.where(relation: 'universal_classifications').pluck(:concept_id)
        assert_equal [['universal_classifications', 'direct']], collected_link_types(thing, target)
        assert_empty DataCycleCore::CollectedConceptContent.where(thing_id: thing.id, concept_id: [source.id, middle.id, leaf.id])
      end

      test 'merging a concept into itself or one of its descendants is refused and changes nothing' do
        scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Merge #{SecureRandom.hex(4)}")
        source = scheme.create_concept('S')
        child = scheme.create_concept('S', 'C')
        grandchild = scheme.create_concept('S', 'C', 'G')

        [source, child, grandchild].product([false, true]).each do |target, destroy_children|
          assert_raises(DataCycleCore::Error::ConceptCycleError) { source.merge_with_children(target, destroy_children:) }
        end
        assert_raises(DataCycleCore::Error::ConceptCycleError) { source.merge_with(grandchild) }

        assert_equal([nil, source.id, child.id], [source, child, grandchild].map { |concept| concept.reload.parent_id })
      end
    end

    private

    # @return [Array<Array(String, String)>] [parent_id, link_type] of every link pointing at +concept+
    def links_to(concept)
      DataCycleCore::ConceptLink.where(child_id: concept.id).pluck(:parent_id, :link_type)
    end
  end

  class ConceptGraphMergeTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include ConceptGraphMergeTests
  end

  class ConceptGraphMergeTransitiveTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include TransitiveClassificationPathTestHelper
    include ConceptGraphMergeTests
  end
end
