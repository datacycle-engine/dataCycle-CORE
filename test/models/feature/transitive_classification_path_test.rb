# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class TransitiveClassificationPathTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include TransitiveClassificationPathTestHelper

    before(:all) do
      @content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'TEST 1 ARTIKEL' })

      @tree2 = DataCycleCore::ConceptScheme.create!(name: 'Tree 2')
      @tree3 = DataCycleCore::ConceptScheme.create!(name: 'Tree 3')
      @tree2.create_concept('parent 1', 'mapped 1')
      @tree3.create_concept('parent 2', 'mapped 2')

      @parent1 = DataCycleCore::Concept.for_tree(@tree2.name).find_by!(internal_name: 'parent 1')
      @mapped1 = DataCycleCore::Concept.for_tree(@tree2.name).find_by!(internal_name: 'mapped 1')
      @parent2 = DataCycleCore::Concept.for_tree(@tree3.name).find_by!(internal_name: 'parent 2')
      @mapped2 = DataCycleCore::Concept.for_tree(@tree3.name).find_by!(internal_name: 'mapped 2')

      @parent1.update!(mapped_concept_ids: [@parent2.id])
      @mapped1.update!(mapped_concept_ids: [@mapped2.id])
    end

    # update_triggers leaves out a trigger it cannot find, for the migration replay that calls it
    # early - so a renamed or dropped trigger would otherwise drop out of the switch unnoticed.
    test 'every trigger update_triggers switches exists' do
      existing = ActiveRecord::Base.connection.select_rows('SELECT tgrelid::regclass::text, tgname FROM pg_trigger WHERE NOT tgisinternal')
      listed = [
        DataCycleCore::Feature::TransitiveClassificationPath::TRANSITIVE_TRIGGERS,
        DataCycleCore::Feature::TransitiveClassificationPath::NON_TRANSITIVE_TRIGGERS
      ].flat_map { |triggers| triggers.flat_map { |table, names| names.map { |name| [table, name] } } }

      assert_empty listed - existing
    end

    # Redmine #52535: inlined, full_concept_content_relations would take the outer
    # `concept_id = ANY (concept_ids)` - its DISTINCT ON allows the push-down - and PostgreSQL would
    # then compare every passed concept with every transitive path: deleting the paths below the
    # 12,545 concepts of a vcloud subtree took 60.8 s instead of 3.0 s. A later migration that
    # redefines the function copies this body, so the fence is pinned here.
    test 'the concept-based generator keeps the concept filter out of its relations CTE' do
      definition = ActiveRecord::Base.connection.select_value("SELECT pg_get_functiondef('public.generate_ccc_from_concept_ids_transitive(uuid[])'::regprocedure)")

      assert_includes definition, 'full_concept_content_relations AS MATERIALIZED ('
    end

    test 'collected_concept_contents link_type set correctly' do
      @content.concept_contents.create(concept_id: @mapped2.id, relation: 'dummy')
      ccc = @content.collected_concept_contents.where(relation: 'dummy')

      assert(ccc.any? { |cc| cc.concept_id == @mapped2.id && cc.link_type == 'direct' })
      assert(ccc.any? { |cc| cc.concept_id == @parent2.id && cc.link_type == 'broader' })
      assert(ccc.any? { |cc| cc.concept_id == @mapped1.id && cc.link_type == 'related' })

      # all mapping paths should be visible as related ccc
      assert(ccc.any? { |cc| cc.concept_id == @parent1.id && cc.link_type == 'related' })
    end
  end
end
