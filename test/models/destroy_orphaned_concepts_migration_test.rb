# frozen_string_literal: true

require 'test_helper'
require DataCycleCore::Engine.root.join('db', 'data_migrate', '20261102115748_destroy_orphaned_concepts')

module DataCycleCore
  # Redmine #52535: until Concept#destroy took its subtree along, deleting a concept left its children
  # behind without a `broader` link - out of the tree, yet still classifying their contents.
  # Exercised against both collected_concept_contents generators.
  module DestroyOrphanedConceptsMigrationTests
    extend ActiveSupport::Concern

    FIRST_ID = '00000000-0000-4000-8000-000000052535'
    LAST_ID = 'ffffffff-ffff-4fff-bfff-ffffffffffff'

    included do
      test 'destroys every concept without a broader link together with its subtree' do
        scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Orphans #{SecureRandom.hex(4)}")
        parent = scheme.create_concept('A')
        orphan = scheme.create_concept('A', 'B')
        orphan_child = scheme.create_concept('A', 'B', 'C')
        kept = scheme.create_concept('D')
        thing = create_content('POI', { name: "Graph Orphans #{SecureRandom.hex(4)}", universal_classifications: [orphan_child.id, kept.id] })
        stored_filter = DataCycleCore::StoredFilter.create!(
          name: 'Graph Orphans Filter',
          user_id: DataCycleCore::User.find_by(email: 'tester@datacycle.at').id,
          language: ['de'],
          parameters: [concept_filter(orphan_child.id, kept.id)]
        )
        # what destroying the parent left behind: the row gone, and its children's links with it
        ActiveRecord::Base.connection.execute(ActiveRecord::Base.sanitize_sql(['DELETE FROM concepts WHERE id = ?', parent.id]))

        assert_nil orphan.reload.parent_concept_link

        run_migration

        assert_empty DataCycleCore::Concept.where(id: [orphan.id, orphan_child.id])
        assert DataCycleCore::Concept.exists?(kept.id)
        assert_equal [kept.id], thing.concept_contents.where(relation: 'universal_classifications').pluck(:concept_id)
        assert_equal [kept.id], stored_filter.reload.parameters.first['v']
      end

      # .claude/traps/security.md: a stored filter whose concept list ends up empty matches every
      # content - an unnamed API endpoint included, which the stored filter usage panel does not list.
      test 'keeps an orphan whose subtree holds the last concept of a concept list and says so' do
        scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Orphans #{SecureRandom.hex(4)}")
        parent = scheme.create_concept('A')
        kept = scheme.create_concept('A', 'B')
        kept_child = scheme.create_concept('A', 'B', 'C')
        destroyed = scheme.create_concept('A', 'E')
        remaining = scheme.create_concept('D')
        user_id = DataCycleCore::User.find_by(email: 'tester@datacycle.at').id
        narrowed = DataCycleCore::StoredFilter.create!(name: 'Graph Orphans Narrowed', user_id:, language: ['de'], parameters: [concept_filter(destroyed.id, remaining.id)])
        endpoint = DataCycleCore::StoredFilter.create!(name: nil, api: true, user_id:, language: ['de'], parameters: [concept_filter(kept_child.id)])
        ActiveRecord::Base.connection.execute(ActiveRecord::Base.sanitize_sql(['DELETE FROM concepts WHERE id = ?', parent.id]))

        messages = run_migration

        assert_equal 2, DataCycleCore::Concept.where(id: [kept.id, kept_child.id]).count
        assert_not DataCycleCore::Concept.exists?(destroyed.id)
        assert_equal [kept_child.id], endpoint.reload.parameters.first['v']
        assert(messages.any? { |message| message.include?(kept.id) && message.include?(endpoint.id) && message.include?('WARNING') })
        assert(messages.any? { |message| message.include?(narrowed.id) && message.exclude?('WARNING') })
      end

      # concept_paths are derived from a root, so a concept created below an orphan has none - and
      # destroying the orphan still takes it along the `broader` links
      test 'keeps an orphan when a concept created below it after it lost its parent is the last of a list' do
        scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Orphans #{SecureRandom.hex(4)}")
        parent = scheme.create_concept('A')
        orphan = scheme.create_concept('A', 'B')
        ActiveRecord::Base.connection.execute(ActiveRecord::Base.sanitize_sql(['DELETE FROM concepts WHERE id = ?', parent.id]))
        late_child = scheme.concepts.create!(name: 'C', parent_concept: orphan.reload)
        user_id = DataCycleCore::User.find_by(email: 'tester@datacycle.at').id
        endpoint = DataCycleCore::StoredFilter.create!(name: nil, api: true, user_id:, language: ['de'], parameters: [concept_filter(late_child.id)])

        assert_not_includes orphan.descendants.ids, late_child.id

        messages = run_migration

        assert_equal 2, DataCycleCore::Concept.where(id: [orphan.id, late_child.id]).count
        assert_equal [late_child.id], endpoint.reload.parameters.first['v']
        assert(messages.any? { |message| message.include?(orphan.id) && message.include?(endpoint.id) && message.include?('WARNING') })
      end

      # orphans go in the order of their ids, so FIRST_ID is checked before LAST_ID is destroyed
      test 'names every list a kept orphan holds the last concept of once the other orphans are gone' do
        scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Orphans #{SecureRandom.hex(4)}")
        parent = scheme.create_concept('A')
        kept = scheme.concepts.create!(id: FIRST_ID, name: 'B', parent_concept: parent)
        destroyed = scheme.concepts.create!(id: LAST_ID, name: 'C', parent_concept: parent)
        user_id = DataCycleCore::User.find_by(email: 'tester@datacycle.at').id
        alone = DataCycleCore::StoredFilter.create!(name: nil, api: true, user_id:, language: ['de'], parameters: [concept_filter(kept.id)])
        shared = DataCycleCore::StoredFilter.create!(name: nil, api: true, user_id:, language: ['de'], parameters: [concept_filter(kept.id, destroyed.id)])
        ActiveRecord::Base.connection.execute(ActiveRecord::Base.sanitize_sql(['DELETE FROM concepts WHERE id = ?', parent.id]))

        messages = run_migration

        assert DataCycleCore::Concept.exists?(kept.id)
        assert_not DataCycleCore::Concept.exists?(destroyed.id)
        warning = messages.find { |message| message.include?(kept.id) && message.include?('WARNING') }

        assert_includes warning, alone.id
        assert_includes warning, shared.id
      end

      test 'leaves no concept list empty when two orphans share one' do
        scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Orphans #{SecureRandom.hex(4)}")
        parent = scheme.create_concept('A')
        orphan_ids = [scheme.create_concept('A', 'B').id, scheme.create_concept('A', 'C').id]
        user_id = DataCycleCore::User.find_by(email: 'tester@datacycle.at').id
        endpoint = DataCycleCore::StoredFilter.create!(name: nil, api: true, user_id:, language: ['de'], parameters: [concept_filter(*orphan_ids)])
        ActiveRecord::Base.connection.execute(ActiveRecord::Base.sanitize_sql(['DELETE FROM concepts WHERE id = ?', parent.id]))

        run_migration

        remaining_ids = DataCycleCore::Concept.where(id: orphan_ids).ids

        assert_equal 1, remaining_ids.size
        assert_equal remaining_ids, endpoint.reload.parameters.first['v']
      end

      # Collection.remove_concept_id_from_parameters edits top-level `v` lists only, so a filter nested
      # in a union keeps the id, and its collection does not lose it.
      test 'names only the collections whose top-level concept lists lose a destroyed concept' do
        scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Orphans #{SecureRandom.hex(4)}")
        parent = scheme.create_concept('A')
        orphan = scheme.create_concept('A', 'B')
        remaining = scheme.create_concept('D')
        user_id = DataCycleCore::User.find_by(email: 'tester@datacycle.at').id
        listing = DataCycleCore::StoredFilter.create!(name: 'Graph Orphans Listing', user_id:, language: ['de'], parameters: [concept_filter(orphan.id, remaining.id)])
        union = { 'c' => 'uf', 'm' => 'i', 'n' => 'Graph Orphans', 't' => 'union', 'v' => [concept_filter(orphan.id)] }
        nesting = DataCycleCore::StoredFilter.create!(name: 'Graph Orphans Nesting', user_id:, language: ['de'], parameters: [union])
        ActiveRecord::Base.connection.execute(ActiveRecord::Base.sanitize_sql(['DELETE FROM concepts WHERE id = ?', parent.id]))

        messages = run_migration

        assert_not DataCycleCore::Concept.exists?(orphan.id)
        assert(messages.any? { |message| message.include?(listing.id) })
        assert(messages.none? { |message| message.include?(nesting.id) })
      end

      test 'repairs the scheme and the link type collected_concept_contents carries' do
        scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Orphans #{SecureRandom.hex(4)}")
        concept = scheme.create_concept('A')
        other_scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Orphans Other #{SecureRandom.hex(4)}")
        thing = create_content('POI', { name: "Graph Orphans #{SecureRandom.hex(4)}", universal_classifications: [concept.id] })
        DataCycleCore::CollectedConceptContent.where(thing_id: thing.id, concept_id: concept.id).update_all(concept_scheme_id: other_scheme.id, link_type: 'broader')

        run_migration

        assert_equal [[scheme.id, 'direct']], DataCycleCore::CollectedConceptContent.where(thing_id: thing.id, concept_id: concept.id).pluck(:concept_scheme_id, :link_type)
      end
    end

    private

    # @return [Array<String>] everything the migration said
    def run_migration
      migration = DestroyOrphanedConcepts.new
      messages = []
      migration.stub(:say, ->(message, _subitem = false) { messages << message.to_s }) { migration.up }
      messages
    end

    def concept_filter(*concept_ids)
      { 'c' => 'a', 'm' => 'i', 'n' => 'Graph Orphans', 't' => 'concept_ids_with_subtree', 'v' => concept_ids }
    end
  end

  class DestroyOrphanedConceptsMigrationTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include DestroyOrphanedConceptsMigrationTests
  end

  class DestroyOrphanedConceptsMigrationTransitiveTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include TransitiveClassificationPathTestHelper
    include DestroyOrphanedConceptsMigrationTests
  end
end
