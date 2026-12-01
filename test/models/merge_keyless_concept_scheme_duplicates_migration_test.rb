# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'
require DataCycleCore::Engine.root.join('db', 'data_migrate', '20261104075611_merge_keyless_concept_scheme_duplicates')

module DataCycleCore
  # [#52971] The data migration merges the keyless schemes the dC-Sync left and the copies and twins the
  # imports created next to them, then keys every keyless scheme of an external system.
  class MergeKeylessConceptSchemeDuplicatesMigrationTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @system = DataCycleCore::ExternalSystem.find_by(identifier: 'local-system')
      @user = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
    end

    test 'removes the keyless copies and keys the scheme holding the most concepts' do
      scheme('MKS Copies')
      holding = scheme('MKS Copies', concepts: ['mks-copied-a', 'mks-copied-b'])
      scheme('MKS Copies', concepts: ['mks-copied-c'])
      referenced = scheme('MKS Copies')
      filter = unnamed_filter(referenced)

      migrate

      assert_equal([holding.id], DataCycleCore::ConceptScheme.where(name: 'MKS Copies').ids)
      assert_equal('MKS Copies', holding.reload.external_key)
      assert_equal(['mks-copied-a', 'mks-copied-b', 'mks-copied-c'], holding.concepts.pluck(:external_key).sort)
      assert_equal([holding.id], filter.reload.parameters.first['v'])
    end

    test 'merges a keyed twin into the scheme reaching more contents, which takes over its key' do
      keyless = scheme('MKS Twin', concepts: ['mks-twin-a'])
      keyed = scheme('MKS Twin', key: 'mks-twin-key', concepts: ['mks-twin-b'])
      2.times { |i| classified_content("MKS Twin A #{i}", 'mks-twin-a') }
      moved_content = classified_content('MKS Twin B', 'mks-twin-b')
      endpoint = unnamed_filter(keyed)
      DataCycleCore::CollectionConceptSchemeLink.create!(collection: endpoint, concept_scheme: keyed)

      calls = capture_destroy_jobs { migrate }

      assert_equal([keyless.id], DataCycleCore::ConceptScheme.where(name: 'MKS Twin').ids)
      assert_equal('mks-twin-key', keyless.reload.external_key)
      assert_equal(keyless.id, concept('mks-twin-b').concept_scheme_id)
      # the destroy of the twin would have cascaded to the rows still naming it
      assert(DataCycleCore::CollectedConceptContent.exists?(thing_id: moved_content.id, concept_id: concept('mks-twin-b').id, concept_scheme_id: keyless.id))
      assert_equal([keyless.id], endpoint.reload.concept_scheme_ids)
      assert_includes(calls.select { |call| call.third == 'execute_things_webhooks_destroy' }.flat_map(&:fourth), moved_content.id)
    end

    test 'leaves schemes alone that are no copies and keys the rest whose name is free' do
      licenses = [scheme('MKS Licenses', key: 'mks-licenses-a'), scheme('MKS Licenses', key: 'mks-licenses-b'), scheme('MKS Licenses')]
      lone = scheme('MKS Lone')
      blocked = scheme('MKS Blocked')
      scheme('MKS Renamed', key: 'MKS Blocked')
      without_system = DataCycleCore::ConceptScheme.create!(name: 'MKS Without System')

      migrate

      assert_equal(licenses.map(&:id).sort, DataCycleCore::ConceptScheme.where(name: 'MKS Licenses').ids.sort)
      assert_equal('MKS Lone', lone.reload.external_key)
      assert_nil(blocked.reload.external_key)
      assert_nil(without_system.reload.external_key)
    end

    private

    def migrate
      migration = MergeKeylessConceptSchemeDuplicates.new
      migration.suppress_messages { migration.up }
    end

    def scheme(name, key: nil, concepts: [])
      concept_scheme = key.nil? ? keyless_concept_scheme(name, external_system_id: @system.id) : DataCycleCore::ConceptScheme.create!(name:, external_system: @system, external_key: key)
      concept_scheme.upsert_all_external_concepts(concepts.map { |external_key| { external_key:, parent_external_key: nil, name: external_key } }) if concepts.any?
      concept_scheme
    end

    def concept(external_key)
      DataCycleCore::Concept.find_by!(external_system_id: @system.id, external_key:)
    end

    def classified_content(name, external_key)
      DataCycleCore::TestPreparations.create_content(
        template_name: 'PrimaryIcon-Place',
        data_hash: { 'name' => name, 'universal_classifications' => [concept(external_key).id] }
      )
    end

    def unnamed_filter(concept_scheme)
      DataCycleCore::StoredFilter.create!(name: nil, user_id: @user.id, language: ['de']).tap do |filter|
        filter.update_columns(parameters: [{ 'c' => 'a', 'm' => 'i', 'n' => 'Baum', 't' => 'concept_scheme_ids', 'v' => [concept_scheme.id] }])
      end
    end

    # [class_name, reference, method_name, thing_ids, receivers] per CacheInvalidationDestroyJob enqueue
    def capture_destroy_jobs(&)
      calls = []
      DataCycleCore::CacheInvalidationDestroyJob.stub(:perform_later, ->(*args) { calls << args }, &)
      calls
    end
  end
end
