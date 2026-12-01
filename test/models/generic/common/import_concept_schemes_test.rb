# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ImportConceptSchemesTest < DataCycleCore::TestCases::ActiveSupportTestCase
    DummyExternalSource = Struct.new(:id, :default_options)
    DummyUtilityObject = Struct.new(:external_source)

    before(:all) do
      @subject = DataCycleCore::Generic::Common::ImportConceptSchemes
      @local_system = DataCycleCore::ExternalSystem.find_by(identifier: 'local-system')
      @remote_system = DataCycleCore::ExternalSystem.find_by(identifier: 'remote-system')
      @utility_object = DummyUtilityObject.new(DummyExternalSource.new('53a82828-d3aa-4765-99ca-7aef176de1c2', {}))
      @db_utility_object = DummyUtilityObject.new(@local_system)

      @existing_local = DataCycleCore::ConceptScheme.create!(name: 'ICSS Local Scheme', external_system_id: @local_system.id, external_key: 'icss-local-key', visibility: ['api'])
      @existing_remote = DataCycleCore::ConceptScheme.create!(name: 'ICSS Remote Scheme', external_system_id: @remote_system.id)
    end

    test 'process_content transforms raw data into concept scheme hash' do
      raw_data = { 'id' => 'cs1', 'name' => 'Scheme One' }
      result = @subject.process_content(utility_object: @utility_object, raw_data:, locale: :de, options: { import: { locales: ['de'] } })

      assert_equal('cs1', result[:external_key])
      assert_equal('Scheme One', result[:name])
      assert_equal(@utility_object.external_source.id, result[:external_system_id])
      assert_equal(DataCycleCore.default_classification_visibilities, result[:visibility])
      assert_empty(result.slice(:created_at, :updated_at))
      assert_not(result.key?(:external_system_identifier))
    end

    test 'process_content falls back to name as external id and applies prefix' do
      raw_data = { 'name' => 'Scheme Two' }
      options = { import: { locales: ['de'], external_id_prefix: 'PRE-' } }
      result = @subject.process_content(utility_object: @utility_object, raw_data:, locale: :de, options:)

      assert_equal('PRE-Scheme Two', result[:external_key])
    end

    test 'process_content returns nil for blank input or missing name' do
      options = { import: { locales: ['de'] } }

      assert_nil(@subject.process_content(utility_object: @utility_object, raw_data: {}, locale: :de, options:))
      assert_nil(@subject.process_content(utility_object: @utility_object, raw_data: { 'id' => 'x', 'name' => 'X' }, locale: :de, options: {}))
      assert_nil(@subject.process_content(utility_object: @utility_object, raw_data: { 'id' => 'x' }, locale: :de, options:))
    end

    test 'process_content only processes allowed locales' do
      raw_data = { 'id' => 'cs1', 'name' => 'Scheme One' }
      options = { import: { locales: ['en'] } }

      assert_nil(@subject.process_content(utility_object: @utility_object, raw_data:, locale: :de, options:))
    end

    test 'process_content excludes configured concept schemes' do
      raw_data = { 'id' => 'cs1', 'name' => 'Excluded Scheme' }
      options = { import: { locales: ['de'], exclude_concept_schemes: ['Excluded Scheme'] } }

      assert_nil(@subject.process_content(utility_object: @utility_object, raw_data:, locale: :de, options:))
    end

    test 'process_content maps concept scheme names' do
      raw_data = { 'name' => 'Old Scheme Name' }
      options = { import: { locales: ['de'], concept_scheme_name_mapping: { 'Old Scheme Name' => 'New Scheme Name' } } }
      result = @subject.process_content(utility_object: @utility_object, raw_data:, locale: :de, options:)

      assert_equal('New Scheme Name', result[:name])
      assert_equal('Old Scheme Name', result[:external_key])
    end

    test 'process_content skips schemes from the current instance' do
      raw_data = { 'id' => 'cs1', 'name' => 'Scheme One', 'external_system_identifier' => 'self-system' }
      options = { import: { locales: ['de'] }, current_instance_identifiers: ['self-system'] }

      assert_nil(@subject.process_content(utility_object: @utility_object, raw_data:, locale: :de, options:))
    end

    test 'process_content uses external_key property when external_system_identifier is present' do
      raw_data = { 'id' => 'cs1', 'name' => 'Scheme One', 'external_system_identifier' => 'other-system', 'external_key' => 'remote-key' }
      result = @subject.process_content(utility_object: @utility_object, raw_data:, locale: :de, options: { import: { locales: ['de'] } })

      assert_equal('remote-key', result[:external_key])
      assert_equal('other-system', result[:external_system_identifier])
    end

    test 'default_visibility prefers configured visibility' do
      assert_equal(['api'], @subject.default_visibility({ import: { concept_scheme_default_visibility: ['api'] } }))
      assert_equal(DataCycleCore.default_classification_visibilities, @subject.default_visibility({}))
    end

    test 'extract_property digs path from options or falls back to identifier' do
      options = { import: { concept_scheme_name_path: 'nested.label' } }

      assert_equal('Deep Name', @subject.extract_property({ 'nested' => { 'label' => 'Deep Name' } }, options, 'name'))
      assert_equal('Plain Name', @subject.extract_property({ 'name' => 'Plain Name' }, {}, 'name'))
    end

    test 'external_system_identifiers_to_ids keeps new schemes and slices allowed keys' do
      data_array = [{ external_key: 'n1', name: 'ICSS Brand New', external_system_id: @local_system.id, visibility: ['api'], extra_key: 'dropped' }]
      result = @subject.external_system_identifiers_to_ids(data_array:, options: {}, utility_object: @db_utility_object)

      assert_equal([{ external_key: 'n1', name: 'ICSS Brand New', external_system_id: @local_system.id, visibility: ['api'] }], result)
    end

    test 'external_system_identifiers_to_ids reuses the external_key of existing schemes' do
      data_array = [{ external_key: 'changed-key', name: 'ICSS Local Scheme', external_system_id: @local_system.id, visibility: ['filter'] }]
      result = @subject.external_system_identifiers_to_ids(data_array:, options: {}, utility_object: @db_utility_object)

      assert_equal('icss-local-key', result.first[:external_key])
    end

    test 'external_system_identifiers_to_ids skips duplicates from other sources by default' do
      data_array = [{ external_key: 'dup-key', name: 'ICSS Remote Scheme', external_system_id: @local_system.id }]
      result = @subject.external_system_identifiers_to_ids(data_array:, options: {}, utility_object: @db_utility_object)

      assert_empty(result)
    end

    test 'external_system_identifiers_to_ids prefixes duplicates when import_duplicates is enabled' do
      data_array = [{ external_key: 'dup-key', name: 'ICSS Remote Scheme', external_system_id: @local_system.id }]
      options = { import: { import_duplicates: true } }
      result = @subject.external_system_identifiers_to_ids(data_array:, options:, utility_object: @db_utility_object)

      assert_equal("#{@local_system.name} - ICSS Remote Scheme", result.first[:name])
    end

    # Redmine #52971: the prefixed scheme of the own system is upserted, not copied once more per run
    test 'external_system_identifiers_to_ids reuses the key of the prefixed scheme of its own system' do
      DataCycleCore::ConceptScheme.create!(name: 'ICSS Prefixed', external_system_id: @remote_system.id, external_key: 'icss-prefixed-remote')
      own = DataCycleCore::ConceptScheme.create!(name: "#{@local_system.name} - ICSS Prefixed", external_system_id: @local_system.id, external_key: 'icss-prefixed-own')
      data_array = [scheme_row('ICSS Prefixed', 'icss-prefixed-fresh')]

      result = @subject.external_system_identifiers_to_ids(data_array:, options: { import: { import_duplicates: true } }, utility_object: @db_utility_object)

      assert_equal([own.name, 'icss-prefixed-own'], result.first.values_at(:name, :external_key))
    end

    test 'external_system_identifiers_to_ids raises when prefixed scheme exists from another source' do
      DataCycleCore::ConceptScheme.create!(name: 'ICSS Conflict', external_system_id: @remote_system.id)
      DataCycleCore::ConceptScheme.create!(name: "#{@local_system.name} - ICSS Conflict", external_system_id: @remote_system.id)
      data_array = [{ external_key: 'conflict-key', name: 'ICSS Conflict', external_system_id: @local_system.id }]
      options = { import: { import_duplicates: true } }

      assert_raises(RuntimeError) do
        @subject.external_system_identifiers_to_ids(data_array:, options:, utility_object: @db_utility_object)
      end
    end

    test 'external_system_identifiers_to_ids resolves external_system_identifier to external_system_id' do
      data_array = [{ external_key: 'es-key', name: 'ICSS ES Scheme', external_system_identifier: 'remote-system' }]
      result = @subject.external_system_identifiers_to_ids(data_array:, options: {}, utility_object: @db_utility_object)

      assert_equal(@remote_system.id, result.first[:external_system_id])
    end

    test 'external_system_identifiers_to_ids creates missing external systems on demand' do
      data_array = [{ external_key: 'new-es-key', name: 'ICSS New ES Scheme', external_system_identifier: 'icss-new-system' }]
      options = { import: { import_external_systems: true } }
      result = @subject.external_system_identifiers_to_ids(data_array:, options:, utility_object: @db_utility_object)
      new_system = DataCycleCore::ExternalSystem.find_by(identifier: 'icss-new-system')

      assert_not_nil(new_system)
      assert_equal(new_system.id, result.first[:external_system_id])
    end

    # Redmine #52971: the upsert matches on (external_system_id, external_key) only, so a scheme of
    # the name without key got a keyless copy per run
    test 'external_system_identifiers_to_ids gives a keyless scheme of the system the import key' do
      scheme = keyless_scheme('ICSS Keyless')
      result = @subject.external_system_identifiers_to_ids(data_array: [scheme_row('ICSS Keyless', 'keyless-key')], options: {}, utility_object: @db_utility_object)

      assert_equal('keyless-key', result.first[:external_key])
      assert_equal('keyless-key', scheme.reload.external_key)
    end

    test 'external_system_identifiers_to_ids prefers a keyed scheme of the name, then one holding concepts' do
      keyless_scheme('ICSS Copies')
      holding = keyless_scheme('ICSS Copies').tap { |cs| cs.create_concept('ICSS Copies Concept') }
      keyless_scheme('ICSS Copies')
      keyed = DataCycleCore::ConceptScheme.create!(name: 'ICSS Twin', external_system_id: @local_system.id, external_key: 'icss-twin-key')
      keyless_twin = keyless_scheme('ICSS Twin')

      result = @subject.external_system_identifiers_to_ids(data_array: [scheme_row('ICSS Copies', 'copies-key'), scheme_row('ICSS Twin', 'ICSS Twin')], options: {}, utility_object: @db_utility_object)

      assert_equal(['copies-key', 'icss-twin-key'], result.pluck(:external_key))
      assert_equal('copies-key', holding.reload.external_key)
      assert_equal(1, DataCycleCore::ConceptScheme.where(name: 'ICSS Copies', external_key: 'copies-key').count)
      assert_equal('icss-twin-key', keyed.reload.external_key)
      assert_nil(keyless_twin.reload.external_key)
    end

    test 'claim_concept_scheme takes the scheme with the import key over an older keyed one holding concepts' do
      older = DataCycleCore::ConceptScheme.create!(name: 'ICSS Pair', external_system_id: @local_system.id, external_key: 'icss-pair-other').tap { |cs| cs.create_concept('ICSS Pair Concept') }
      newer = DataCycleCore::ConceptScheme.create!(name: 'ICSS Pair', external_system_id: @local_system.id, external_key: 'icss-pair')

      assert_equal(newer, @subject.claim_concept_scheme([older, newer], scheme_row('ICSS Pair', 'icss-pair')))
    end

    # a keyless scheme left keyless next to its keyed twin is a pair the data migration merges
    test 'claim_concept_scheme takes a keyed scheme over an older keyless one holding concepts, which stays keyless' do
      keyless = keyless_scheme('ICSS Held').tap { |cs| cs.create_concept('ICSS Held Concept') }
      keyed = DataCycleCore::ConceptScheme.create!(name: 'ICSS Held', external_system_id: @local_system.id, external_key: 'icss-held')

      assert_equal(keyed, @subject.claim_concept_scheme([keyless, keyed], scheme_row('ICSS Held', 'icss-held-import')))
      assert_nil(keyless.reload.external_key)
    end

    # the upsert would hit the scheme holding the key and write the row's name onto it, with
    # import_duplicates the prefixed one
    test 'external_system_identifiers_to_ids drops the row whose key a scheme of another name holds' do
      DataCycleCore::ConceptScheme.create!(name: 'ICSS Key Holder', external_system_id: @local_system.id, external_key: 'held-key')
      keyless = keyless_scheme('ICSS Key Seeker')

      [{}, { import: { import_duplicates: true } }].each do |options|
        assert_empty(@subject.external_system_identifiers_to_ids(data_array: [scheme_row('ICSS Key Seeker', 'held-key')], options:, utility_object: @db_utility_object), options.inspect)
      end
      assert_nil(keyless.reload.external_key)
    end

    test 'external_system_identifiers_to_ids takes the scheme of its own system when another system shares the name' do
      DataCycleCore::ConceptScheme.create!(name: 'ICSS Shared', external_system_id: @remote_system.id, external_key: 'remote-shared')
      own = keyless_scheme('ICSS Shared')
      result = @subject.external_system_identifiers_to_ids(data_array: [scheme_row('ICSS Shared', 'own-shared')], options: {}, utility_object: @db_utility_object)

      assert_equal(['own-shared', 'ICSS Shared'], result.first.values_at(:external_key, :name))
      assert_equal('own-shared', own.reload.external_key)
    end

    # an import that loaded the schemes before one of them was destroyed, e.g. by the merge migration
    test 'claim_concept_scheme answers for the key holder when the loaded scheme is gone' do
      stale = keyless_scheme('ICSS Merged')
      stale.class.where(id: stale.id).delete_all
      survivor = DataCycleCore::ConceptScheme.create!(name: 'ICSS Merged', external_system_id: @local_system.id)

      assert_equal(survivor, @subject.claim_concept_scheme([stale], scheme_row('ICSS Merged', 'ICSS Merged')))
      assert_nil(@subject.claim_concept_scheme([stale], scheme_row('ICSS Merged', 'other-key')))
    end

    private

    def keyless_scheme(name)
      keyless_concept_scheme(name, external_system_id: @local_system.id)
    end

    def scheme_row(name, external_key)
      { external_key:, name:, external_system_id: @local_system.id, visibility: ['api'] }
    end
  end
end
