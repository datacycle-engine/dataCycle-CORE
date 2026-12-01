# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Redmine #52535: the set-based concept writes re-parent without the check moves and merges run, so
  # a batch that closes a `broader` cycle is rejected as a whole - the cycle would have neither paths
  # nor collected_concept_contents.
  class ConceptSchemeBulkImportCycleTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @external_system = DataCycleCore::ExternalSystem.find_by(identifier: 'local-system')
    end

    test 'a batch whose rows name each other as parents is rejected' do
      scheme = create_scheme

      assert_raises(DataCycleCore::Error::ConceptCycleError) do
        scheme.insert_all_external_concepts([row('cycle:a', parent: 'cycle:b'), row('cycle:b', parent: 'cycle:a')])
      end

      assert_not DataCycleCore::Concept.exists?(concept_scheme_id: scheme.id)
    end

    test 'a batch moving a concept below one of its descendants is rejected' do
      scheme = create_scheme
      scheme.upsert_all_external_concepts([row('cycle:a'), row('cycle:b', parent: 'cycle:a'), row('cycle:c')])

      assert_raises(DataCycleCore::Error::ConceptCycleError) do
        scheme.upsert_all_external_concepts([row('cycle:a', parent: 'cycle:b'), row('cycle:c', parent: 'cycle:a')])
      end

      assert_equal({ 'cycle:a' => nil, 'cycle:b' => 'cycle:a', 'cycle:c' => nil }, parent_keys(scheme))
    end

    test 'a batch moving a concept within the tree is imported' do
      scheme = create_scheme
      scheme.upsert_all_external_concepts([row('cycle:a'), row('cycle:b', parent: 'cycle:a'), row('cycle:c')])

      scheme.upsert_all_external_concepts([row('cycle:c', parent: 'cycle:b')])

      assert_equal({ 'cycle:a' => nil, 'cycle:b' => 'cycle:a', 'cycle:c' => 'cycle:b' }, parent_keys(scheme))
    end

    private

    def create_scheme
      DataCycleCore::ConceptScheme.create!(name: "Bulk Import Cycle #{SecureRandom.hex(4)}", external_system: @external_system)
    end

    def row(external_key, parent: nil)
      { external_key:, parent_external_key: parent, name: external_key }
    end

    # @return [Hash{String => String, nil}] external_key => the parent's external_key, per concept of +scheme+
    def parent_keys(scheme)
      DataCycleCore::Concept.where(concept_scheme_id: scheme.id).includes(:parent).to_h { |concept| [concept.external_key, concept.parent&.external_key] }
    end
  end
end
