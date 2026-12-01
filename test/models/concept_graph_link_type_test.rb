# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Redmine #52535: collected_concept_contents.link_type follows one precedence - direct, then
  # visible, then related, then broader - and depends on neither the relation the concept arrives
  # under nor the order of uuids. Exercised against both collected_concept_contents generators.
  module ConceptGraphLinkTypeTests
    extend ActiveSupport::Concern

    LOW_ROOT_ID = '00000000-0000-4000-8000-000000052535'
    HIGH_ROOT_ID = 'ffffffff-ffff-4fff-bfff-ffffffffffff'

    # The non-transitive generator ranks a concept's row from its direct part against the one from
    # its related part by a CASE alone; without it, the UNION's hash order would pick either, so one
    # such pair would pass half the time. The tests of that ranking check this many pairs at once.
    TIED_PAIRS = 12

    included do
      test 'a concept classifying a content under two relations keeps its link type in both' do
        scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Link Type #{SecureRandom.hex(4)}")
        parent = scheme.create_concept('A')
        concept = scheme.create_concept('A', 'B')
        mapping = DataCycleCore::ConceptScheme.create!(name: "Graph Link Type Mapping #{SecureRandom.hex(4)}").create_concept('M')
        create_mapping(mapping, concept)
        thing = create_content('POI', { name: "Graph Link Type #{SecureRandom.hex(4)}" })

        classify(thing, concept, relation: 'graph_tags_a')
        classify(thing, concept, relation: 'graph_tags_b')

        assert_equal [['graph_tags_a', 'direct'], ['graph_tags_b', 'direct']], collected_link_types(thing, concept)
        assert_equal [['graph_tags_a', 'broader'], ['graph_tags_b', 'broader']], collected_link_types(thing, parent)
        assert_equal [['graph_tags_a', 'related'], ['graph_tags_b', 'related']], collected_link_types(thing, mapping)
      end

      test 'a direct classification wins over the same concept reached through a mapping' do
        scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Link Type #{SecureRandom.hex(4)}")
        mapping_scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Link Type Mapping #{SecureRandom.hex(4)}")
        thing = create_content('POI', { name: "Graph Link Type #{SecureRandom.hex(4)}" })

        mappings = Array.new(tied_pairs) do |index|
          concept = scheme.create_concept("A#{index}")
          mapping = mapping_scheme.create_concept("M#{index}")
          create_mapping(mapping, concept)
          classify(thing, concept, relation: 'graph_tags')
          classify(thing, mapping, relation: 'graph_tags')
          mapping
        end

        assert_equal(Array.new(tied_pairs) { [['graph_tags', 'direct']] }, mappings.map { |mapping| collected_link_types(thing, mapping) })
      end

      test 'an ancestor of a classification that also maps another one is related' do
        scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Link Type #{SecureRandom.hex(4)}")
        mapped_scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Link Type Mapped #{SecureRandom.hex(4)}")
        thing = create_content('POI', { name: "Graph Link Type #{SecureRandom.hex(4)}" })

        ancestors = Array.new(tied_pairs) do |index|
          ancestor = scheme.create_concept("A#{index}")
          mapped = mapped_scheme.create_concept("X#{index}")
          create_mapping(ancestor, mapped)
          classify(thing, scheme.create_concept("A#{index}", 'B'), relation: 'graph_tags')
          classify(thing, mapped, relation: 'graph_tags')
          ancestor
        end

        assert_equal(Array.new(tied_pairs) { [['graph_tags', 'related']] }, ancestors.map { |ancestor| collected_link_types(thing, ancestor) })
      end

      # The transitive generator ranked the concepts of a scheme along a path by comparing their own
      # paths, so a mapping onto a concept of the same scheme came out `related` or `broader`
      # depending on which of the two roots had the greater uuid.
      test 'a mapping within one scheme is related when its root has the lower uuid' do
        assert_mapping_within_scheme_related(mapping_root_id: LOW_ROOT_ID, mapped_root_id: HIGH_ROOT_ID)
      end

      test 'a mapping within one scheme is related when its root has the higher uuid' do
        assert_mapping_within_scheme_related(mapping_root_id: HIGH_ROOT_ID, mapped_root_id: LOW_ROOT_ID)
      end
    end

    private

    # The transitive generator ranks those rows within a single SELECT, so one pair pins it there.
    def tied_pairs
      DataCycleCore::Feature::TransitiveClassificationPath.enabled? ? 1 : TIED_PAIRS
    end

    def assert_mapping_within_scheme_related(mapping_root_id:, mapped_root_id:)
      scheme = DataCycleCore::ConceptScheme.create!(name: "Graph Link Type #{SecureRandom.hex(4)}")
      mapped_root = scheme.concepts.create!(id: mapped_root_id, name: 'R1')
      mapped = scheme.concepts.create!(name: 'X', parent_concept: mapped_root)
      mapping_root = scheme.concepts.create!(id: mapping_root_id, name: 'R2')
      mapping = scheme.concepts.create!(name: 'P', parent_concept: mapping_root)
      create_mapping(mapping, mapped)
      thing = create_content('POI', { name: "Graph Link Type #{SecureRandom.hex(4)}" })

      classify(thing, mapped, relation: 'graph_tags')

      assert_equal [['graph_tags', 'direct']], collected_link_types(thing, mapped)
      assert_equal [['graph_tags', 'broader']], collected_link_types(thing, mapped_root)
      assert_equal [['graph_tags', 'related']], collected_link_types(thing, mapping)
      assert_equal [['graph_tags', 'broader']], collected_link_types(thing, mapping_root)
    end
  end

  class ConceptGraphLinkTypeTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include ConceptGraphLinkTypeTests
  end

  class ConceptGraphLinkTypeTransitiveTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include TransitiveClassificationPathTestHelper
    include ConceptGraphLinkTypeTests
  end
end
