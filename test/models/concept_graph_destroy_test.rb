# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Redmine #52535: destroying a concept takes its subtree with it, as the delete dialog announces
  # ("Diese werden mitgelöscht!"), and every concept runs the callbacks it owes its contents exactly
  # once. Exercised against both collected_concept_contents generators.
  module ConceptGraphDestroyTests
    extend ActiveSupport::Concern

    included do
      test 'destroying a concept destroys its subtree and unclassifies the contents' do
        scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Destroy #{SecureRandom.hex(4)}")
        root = scheme.create_concept('A')
        child = scheme.create_concept('A', 'B')
        grandchild = scheme.create_concept('A', 'B', 'C')
        sibling = scheme.create_concept('D')
        thing = create_content('POI', { name: "Graph Destroy #{SecureRandom.hex(4)}", universal_classifications: [grandchild.id, sibling.id] })

        root.destroy!

        assert_empty DataCycleCore::Concept.where(id: [root.id, child.id, grandchild.id])
        assert DataCycleCore::Concept.exists?(sibling.id)
        assert_equal [sibling.id], thing.concept_contents.where(relation: 'universal_classifications').pluck(:concept_id)
        assert_equal [['universal_classifications', 'direct']], collected_link_types(thing, sibling)
        assert_empty DataCycleCore::CollectedConceptContent.where(thing_id: thing.id, concept_id: [root.id, child.id, grandchild.id])
      end

      # an earlier move below an own descendant could close such a cycle
      test 'destroying a concept on a broader cycle destroys the cycle' do
        scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Destroy Cycle #{SecureRandom.hex(4)}")
        first = scheme.create_concept('A')
        second = scheme.create_concept('A', 'B')
        DataCycleCore::ConceptLink.broader.where(child_id: first.id).update_all(parent_id: second.id)

        first.reload.destroy!

        assert_empty DataCycleCore::Concept.where(id: [first.id, second.id])
      end

      test 'destroying a concept scheme destroys each of its concepts once' do
        scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Destroy Scheme #{SecureRandom.hex(4)}")
        concept_ids = [
          scheme.create_concept('A'),
          scheme.create_concept('A', 'B'),
          scheme.create_concept('A', 'B', 'C'),
          scheme.create_concept('D')
        ].map(&:id)

        cleaned_ids = []
        DataCycleCore::Collection.stub(:remove_concept_id_from_parameters, ->(id) { cleaned_ids << id }) do
          scheme.destroy!
        end

        assert_empty DataCycleCore::Concept.where(id: concept_ids)
        assert_equal concept_ids.sort, (cleaned_ids - [scheme.id]).sort
      end
    end
  end

  class ConceptGraphDestroyTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include ConceptGraphDestroyTests
  end

  class ConceptGraphDestroyTransitiveTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include TransitiveClassificationPathTestHelper
    include ConceptGraphDestroyTests

    # A mapping from another scheme leads a path into the subtree without passing its root. Left in
    # place, such a path is deleted by the cascade of each descendant on it, and each deletion
    # regenerates the collected_concept_contents of every concept on the path again.
    test 'the up-front delete takes the paths that enter the subtree through a mapping' do
      root, child, grandchild, = build_subtree_mapped_from_outside
      subtree_paths = DataCycleCore::ConceptPathsTransitive.where('full_path_ids && ARRAY[?]::uuid[]', [root.id, child.id, grandchild.id])

      assert_predicate subtree_paths.where.not('full_path_ids && ARRAY[?]::uuid[]', root.id), :exists?

      root.send(:delete_transitive_paths_through_subtree)

      assert_not subtree_paths.exists?
    end

    test 'destroying a subtree mapped from another scheme unclassifies its contents along the mapping' do
      root, child, grandchild, mapping = build_subtree_mapped_from_outside
      thing = create_content('POI', { name: "Graph Destroy Mapped #{SecureRandom.hex(4)}", universal_classifications: [grandchild.id] })

      assert_equal [['universal_classifications', 'related']], collected_link_types(thing, mapping)

      root.destroy!

      assert_empty DataCycleCore::CollectedConceptContent.where(thing_id: thing.id, concept_id: [root.id, child.id, grandchild.id, mapping.id])
    end

    # A concept moved below its own child before the guard existed keeps its last concept_paths row,
    # which still names its old ancestors although no `broader` link leads there any more.
    test 'the up-front delete spares a cycle that has left the subtree' do
      scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Destroy Cycle Left #{SecureRandom.hex(4)}")
      root = scheme.create_concept('A')
      scheme.create_concept('A', 'S')
      looped = scheme.create_concept('A', 'X')
      looped_child = scheme.create_concept('A', 'X', 'Y')
      mapping = DataCycleCore::ConceptScheme.create!(name: "Graph Destroy Mapping #{SecureRandom.hex(4)}").create_concept('M')
      create_mapping(mapping, looped)
      thing = create_content('POI', { name: "Graph Destroy Cycle Left #{SecureRandom.hex(4)}", universal_classifications: [looped.id] })
      DataCycleCore::ConceptLink.broader.where(child_id: looped.id).update_all(parent_id: looped_child.id)

      assert_equal [['universal_classifications', 'related']], collected_link_types(thing, mapping)

      root.destroy!

      assert DataCycleCore::Concept.exists?(looped.id)
      assert_equal [['universal_classifications', 'related']], collected_link_types(thing, mapping)
    end

    private

    # @return [Array<DataCycleCore::Concept>] root, child and grandchild of a tree, and the concept of
    #   another scheme that maps the child
    def build_subtree_mapped_from_outside
      scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Destroy Mapped #{SecureRandom.hex(4)}")
      root = scheme.create_concept('A')
      child = scheme.create_concept('A', 'B')
      grandchild = scheme.create_concept('A', 'B', 'C')
      mapping = DataCycleCore::ConceptScheme.create!(name: "Graph Destroy Mapping #{SecureRandom.hex(4)}").create_concept('M')
      create_mapping(mapping, child)

      [root, child, grandchild, mapping]
    end
  end
end
