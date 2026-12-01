# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Redmine #52535: a move must not close a cycle (a tree without a root has no paths, so its
  # contents drop out of collected_concept_contents), and collected_concept_contents has to follow a
  # move into another scheme and reach the contents classified through a mapping in the moved
  # subtree. Exercised against both collected_concept_contents generators.
  module ConceptGraphMoveTests
    extend ActiveSupport::Concern

    included do
      test 'moving a concept below itself or one of its descendants is refused and changes nothing' do
        scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Move #{SecureRandom.hex(4)}")
        root = scheme.create_concept('A')
        child = scheme.create_concept('A', 'B')
        grandchild = scheme.create_concept('A', 'B', 'C')

        [root, child, grandchild].each do |target|
          assert_raises(DataCycleCore::Error::ConceptCycleError) { root.move_to_scheme(target.id, scheme.id) }
        end
        assert_raises(DataCycleCore::Error::ConceptCycleError) { root.move_after(scheme, nil, grandchild) }
        assert_raises(DataCycleCore::Error::ConceptCycleError) { root.move_after(scheme, grandchild) }

        assert_equal([nil, root.id, child.id], [root, child, grandchild].map { |concept| concept.reload.parent_id })
        assert_equal [grandchild.id, child.id, root.id], DataCycleCore::ConceptPath.find(grandchild.id).full_path_ids
      end

      # move_to_path merges the descendants away first, which removes the target's path the guard reads
      test 'moving a concept along its own subtree with destroy_children is refused and changes nothing' do
        scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Move #{SecureRandom.hex(4)}")
        root = scheme.create_concept('A')
        child = scheme.create_concept('A', 'B')

        assert_raises(DataCycleCore::Error::ConceptCycleError) do
          root.move_to_path([scheme.name, 'A', 'B', 'C'], destroy_children: true)
        end

        assert_equal root.id, child.reload.parent_id
        assert_nil root.reload.parent_id
      end

      test 'moving a concept into another scheme moves its collected_concept_contents along' do
        source_scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Move Source #{SecureRandom.hex(4)}")
        target_scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Move Target #{SecureRandom.hex(4)}")
        source_scheme.create_concept('A')
        moved = source_scheme.create_concept('A', 'B')
        leaf = source_scheme.create_concept('A', 'B', 'C')
        new_parent = target_scheme.create_concept('T')
        thing = create_content('POI', { name: "Graph Move #{SecureRandom.hex(4)}", universal_classifications: [leaf.id] })

        moved.move_to_scheme(new_parent.id, target_scheme.id)

        assert_equal({ leaf.id => target_scheme.id, moved.id => target_scheme.id, new_parent.id => target_scheme.id }, collected_schemes(thing))
      end

      test 'moving a root concept into another scheme moves its collected_concept_contents along' do
        source_scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Move Source #{SecureRandom.hex(4)}")
        target_scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Move Target #{SecureRandom.hex(4)}")
        root = source_scheme.create_concept('A')
        leaf = source_scheme.create_concept('A', 'B')
        thing = create_content('POI', { name: "Graph Move #{SecureRandom.hex(4)}", universal_classifications: [leaf.id] })

        root.move_to_scheme(nil, target_scheme.id)

        assert_equal({ leaf.id => target_scheme.id, root.id => target_scheme.id }, collected_schemes(thing))
      end

      # the way a set-based write such as ConceptSchemeExtensions::BulkImport changes a scheme: no link
      # and no path name changes along, so only the scheme-change triggers regenerate. The path then
      # mixes two schemes, and both generators still take the link types from the links: ranked per
      # scheme, the root - the one concept left in source_scheme - would count as direct.
      test 'a scheme change alone moves the collected_concept_contents along' do
        source_scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Move Source #{SecureRandom.hex(4)}")
        target_scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Move Target #{SecureRandom.hex(4)}")
        root = source_scheme.create_concept('A')
        moved = source_scheme.create_concept('A', 'B')
        leaf = source_scheme.create_concept('A', 'B', 'C')
        thing = create_content('POI', { name: "Graph Move #{SecureRandom.hex(4)}", universal_classifications: [leaf.id] })

        DataCycleCore::Concept.where(id: moved.id).update_all(concept_scheme_id: target_scheme.id)

        assert_equal({ leaf.id => target_scheme.id, moved.id => target_scheme.id, root.id => source_scheme.id }, collected_schemes(thing))
        assert_equal(
          [[['universal_classifications', 'direct']], [['universal_classifications', 'broader']], [['universal_classifications', 'broader']]],
          [leaf, moved, root].map { |concept| collected_link_types(thing, concept) }
        )
      end

      # Redmine #53008: an import that delivers a concept from another scheme of the same name moves it
      # in the upsert's ON CONFLICT DO UPDATE. Its paths stay the same, so only the scheme-change
      # triggers regenerate, and the old scheme's destroy would cascade to the rows still naming it.
      test 'an upsert into a scheme of the same name moves the collected_concept_contents along' do
        external_system = DataCycleCore::ExternalSystem.find_by(identifier: 'local-system')
        name = "Graph Move Twin #{SecureRandom.hex(4)}"
        source_scheme = DataCycleCore::ConceptScheme.create!(name:, external_system:)
        target_scheme = DataCycleCore::ConceptScheme.create!(name:, external_system:, external_key: "#{name} twin")
        rows = [{ external_key: "#{name}:a", parent_external_key: nil, name: 'A' }, { external_key: "#{name}:b", parent_external_key: "#{name}:a", name: 'B' }]
        source_scheme.upsert_all_external_concepts(rows)
        root, leaf = rows.map { |row| DataCycleCore::Concept.find_by!(external_system_id: external_system.id, external_key: row[:external_key]) }
        thing = create_content('POI', { name: "Graph Move #{SecureRandom.hex(4)}", universal_classifications: [leaf.id] })

        assert_equal({ leaf.id => source_scheme.id, root.id => source_scheme.id }, collected_schemes(thing))

        target_scheme.upsert_all_external_concepts(rows)
        source_scheme.reload.destroy!

        assert_equal({ leaf.id => target_scheme.id, root.id => target_scheme.id }, collected_schemes(thing))
      end

      test 'merging into a concept of another scheme moves the collected_concept_contents along' do
        source_scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Move Source #{SecureRandom.hex(4)}")
        target_scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Move Target #{SecureRandom.hex(4)}")
        source = source_scheme.create_concept('S')
        child = source_scheme.create_concept('S', 'SC')
        target = target_scheme.create_concept('T')
        thing = create_content('POI', { name: "Graph Move #{SecureRandom.hex(4)}", universal_classifications: [child.id] })

        source.merge_with_children(target)

        assert_equal({ child.id => target_scheme.id, target.id => target_scheme.id }, collected_schemes(thing))
      end

      test 'moving a mapping concept updates the contents it classifies through the mapping' do
        scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Move #{SecureRandom.hex(4)}")
        old_parent = scheme.create_concept('P')
        mapping = scheme.create_concept('P', 'M')
        new_parent = scheme.create_concept('Q')
        mapped = DataCycleCore::ConceptScheme.create!(name: "Graph Move Mapped #{SecureRandom.hex(4)}").create_concept('X')
        create_mapping(mapping, mapped)
        thing = create_content('POI', { name: "Graph Move #{SecureRandom.hex(4)}", universal_classifications: [mapped.id] })

        assert_equal [['universal_classifications', 'broader']], collected_link_types(thing, old_parent)

        mapping.move_to_scheme(new_parent.id, scheme.id)

        assert_empty collected_link_types(thing, old_parent)
        assert_equal [['universal_classifications', 'broader']], collected_link_types(thing, new_parent)
        assert_equal [['universal_classifications', 'related']], collected_link_types(thing, mapping)
      end

      # why the scheme-change triggers regenerate rather than rewrite concept_scheme_id: `hidden`
      # follows the hidden_mappings of the scheme the mapping concept is in (#47172)
      test 'moving a mapping concept into a scheme with hidden mappings hides the contents it classifies through the mapping' do
        visible_scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Move Visible #{SecureRandom.hex(4)}")
        hidden_scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Move Hidden #{SecureRandom.hex(4)}", hidden_mappings: true)
        mapping = visible_scheme.create_concept('M')
        mapped = DataCycleCore::ConceptScheme.create!(name: "Graph Move Mapped #{SecureRandom.hex(4)}").create_concept('X')
        create_mapping(mapping, mapped)
        thing = create_content('POI', { name: "Graph Move #{SecureRandom.hex(4)}", universal_classifications: [mapped.id] })

        assert_equal [[visible_scheme.id, false]], collected_scheme_and_hidden(thing, mapping)

        mapping.move_to_scheme(nil, hidden_scheme.id)

        assert_equal [[hidden_scheme.id, true]], collected_scheme_and_hidden(thing, mapping)
      end
    end

    private

    # @return [Array<Array(String, Boolean)>] [concept_scheme_id, hidden] of every
    #   collected_concept_contents row of +thing+ for +concept+
    def collected_scheme_and_hidden(thing, concept)
      DataCycleCore::CollectedConceptContent.where(thing_id: thing.id, concept_id: concept.id).pluck(:concept_scheme_id, :hidden)
    end

    # @return [Hash{String => String}] concept id => concept_scheme_id of the content's
    #   collected_concept_contents under universal_classifications
    def collected_schemes(thing)
      DataCycleCore::CollectedConceptContent.where(thing_id: thing.id, relation: 'universal_classifications').pluck(:concept_id, :concept_scheme_id).to_h
    end
  end

  class ConceptGraphMoveTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include ConceptGraphMoveTests

    TRIGGER_TYPE_ROW = 1 # bit 0 of pg_trigger.tgtype, see PostgreSQL's catalog/pg_trigger.h

    # A move rewrites the concept_paths row of every concept in the moved subtree. Fired once per row,
    # the trigger regenerated the contents below each of those concepts - a content k levels below
    # the moved concept k times.
    test 'a concept_paths update regenerates collected_concept_contents once per statement' do
      trigger_type = ActiveRecord::Base.connection.select_value(<<~SQL.squish)
        SELECT tgtype FROM pg_trigger
        WHERE tgrelid = 'concept_paths'::regclass AND tgname = 'update_collected_concept_content_relations_trigger'
      SQL

      assert_equal 0, trigger_type & TRIGGER_TYPE_ROW
    end

    # PL/pgSQL plans a statement that uses no variable once per session, sized by the transition
    # tables of its first call: after a 1-row UPDATE, a join of the old and the new table ran as a
    # nested loop for every later one - 20,000 rows took 15.8 s instead of 8 ms. EXCEPT is planned as
    # a hashed set operation whatever the first call's size. A later migration that redefines these
    # functions copies their bodies, so the comparison is pinned here.
    test 'the statement triggers compare their transition tables without joining them' do
      [
        'generate_collected_concept_content_relations_trigger_3',
        'concepts_update_ccc_scheme_trigger_function',
        'concepts_update_transitive_ccc_scheme_trigger_function'
      ].each do |function|
        definition = ActiveRecord::Base.connection.select_value("SELECT pg_get_functiondef('public.#{function}()'::regprocedure)")

        assert_includes definition, 'EXCEPT', function
        assert_no_match(/JOIN (old|new)_/, definition, function)
      end
    end

    # No collected_concept_contents column depends on a name, so the row deleted here stays missing
    # until a change of the paths themselves regenerates it.
    test 'a concept_paths update that only renames regenerates no collected_concept_contents' do
      scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Move #{SecureRandom.hex(4)}")
      parent = scheme.create_concept('A')
      concept = scheme.create_concept('A', 'B')
      thing = create_content('POI', { name: "Graph Move #{SecureRandom.hex(4)}", universal_classifications: [concept.id] })
      DataCycleCore::CollectedConceptContent.where(thing_id: thing.id, concept_id: parent.id).delete_all

      parent.update!(name: 'A renamed')

      assert_equal 'A renamed', DataCycleCore::ConceptPath.find(concept.id).full_path_names.second
      assert_empty collected_link_types(thing, parent)
    end
  end

  class ConceptGraphMoveTransitiveTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include TransitiveClassificationPathTestHelper
    include ConceptGraphMoveTests
  end
end
