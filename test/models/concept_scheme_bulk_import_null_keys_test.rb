# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Redmine #53359: the set-based concept writes join a row to its concept by external_key with `=` and
  # by external_system_id NULL-safe. A classifications.yml tree without external_source carries no
  # external_system_id, and a root carries no parent_external_key.
  class ConceptSchemeBulkImportNullKeysTest < DataCycleCore::TestCases::ActiveSupportTestCase
    test 'a tree without an external system is linked on its first import' do
      scheme = create_scheme

      scheme.upsert_all_external_concepts(tree_rows)

      assert_equal({ 'null-keys:root' => nil, 'null-keys:child' => 'null-keys:root' }, parent_keys(scheme))
    end

    test 'a repeated import of a tree without an external system changes nothing' do
      scheme = create_scheme
      scheme.upsert_all_external_concepts(tree_rows)

      result = scheme.upsert_all_external_concepts(tree_rows)

      assert_equal(['null-keys:child', 'null-keys:root'], DataCycleCore::Concept.where(id: result.pluck('child_id')).pluck(:external_key).sort)
      assert_equal([], result.select { |row| row.values_at('renamed', 'changed', 'moved', 'linked').any? })
    end

    # IS NOT DISTINCT FROM on the key would join a row without parent_external_key to every concept of
    # its system without external_key as its parent
    test 'a row without parent_external_key makes its concept a root beside a concept without external_key' do
      scheme = create_scheme
      scheme.upsert_all_external_concepts(tree_rows)
      DataCycleCore::Concept.create!(name: 'null-keys:keyless', concept_scheme: scheme)

      scheme.upsert_all_external_concepts([row('null-keys:child')])

      assert_equal({ 'null-keys:root' => nil, 'null-keys:child' => nil, nil => nil }, parent_keys(scheme))
    end

    private

    def create_scheme
      DataCycleCore::ConceptScheme.create!(name: "Bulk Import Null Keys #{SecureRandom.hex(4)}")
    end

    def tree_rows
      [row('null-keys:root'), row('null-keys:child', parent: 'null-keys:root')]
    end

    def row(external_key, parent: nil)
      { external_key:, parent_external_key: parent, name: external_key }
    end

    # @return [Hash{String, nil => String, nil}] external_key => the parent's external_key, per concept of +scheme+
    def parent_keys(scheme)
      DataCycleCore::Concept.where(concept_scheme_id: scheme.id).includes(:parent).to_h { |concept| [concept.external_key, concept.parent&.external_key] }
    end
  end
end
