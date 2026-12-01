# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module DcImportDataHelperTransform
    def self.suffixed(identifier)
      "#{identifier}_x"
    end
  end

  module DcImportDataHelperProcessor
    def self.tag(data, _utility_object)
      data.merge('tagged' => true)
    end
  end

  module DcImportDataHelperPriorityProvider
    def self.list(**)
      ['system-a', 'system-b']
    end
  end

  DcImportDataHelperDummyUtilityObject = Struct.new(:merged_config, :external_source) do
    def step_config(_config)
      (merged_config || {}).with_indifferent_access
    end
  end

  class GenericCommonImportFunctionsDataHelperTest < DataCycleCore::TestCases::ActiveSupportTestCase
    SUBJECT = DataCycleCore::Generic::Common::ImportFunctions

    before(:all) do
      @external_source = DataCycleCore::ExternalSystem.create!(
        name: 'Import Data Helper Test System',
        identifier: 'import-data-helper-test-system',
        default_options: {},
        config: {
          'import_config' => {
            'functions test' => {
              'source_type' => 'ifdh_things',
              'import_strategy' => 'DataCycleCore::Generic::Common::ImportContents'
            }
          }
        }
      )
    end

    after(:all) do
      DataCycleCore::MongoHelper.drop_mongo_db('import-data-helper-test-system')
    end

    def utility_object(source_type, locales: [:de])
      DataCycleCore::Generic::ImportObject.new(
        external_source: @external_source,
        locales:,
        import: {
          source_type:,
          name: 'functions test',
          import_strategy: 'DataCycleCore::Generic::Common::ImportContents'
        }
      )
    end

    # An Artikel imported from the mongo document 'doc-1' of the collection +source_type+.
    def mongo_sourced_artikel(external_key, source_type: 'authors')
      SUBJECT.process_step(
        utility_object: utility_object(source_type),
        raw_data: { 'dc_external_id' => 'doc-1', 'external_key' => external_key, 'name' => 'MS Artikel' },
        transformation: ->(data) { data },
        default: { template: 'Artikel' },
        config: {}
      )
    end

    def dummy_source(identifier: 'dummy-system', name: 'Dummy System')
      Struct.new(:identifier, :name).new(identifier, name)
    end

    # ---- pure helpers ----

    test 'default_classification resolves a classification id from tree label and name' do
      ids = SUBJECT.send(:default_classification, value: 'Tag 3', tree_label: 'Tags')

      assert_equal 1, ids.size
      assert_includes get_concept_ids('Tags', 'Tag 3'), ids.first
    end

    test 'load_default_values maps configured default values to classification ids' do
      assert_nil SUBJECT.load_default_values(nil)
      assert_nil SUBJECT.load_default_values({})

      result = SUBJECT.load_default_values({ 'my_tags' => { value: 'Tag 3', tree_label: 'Tags' } })

      assert_equal get_concept_ids('Tags', 'Tag 3').first, result['my_tags'].first
    end

    test 'transform_external_system_data! applies identifier mapping and transformation' do
      merged = {
        'import_external_system_data' => true,
        'external_system_identifier_mapping' => { 'old' => 'mapped' },
        'external_system_identifier_transformation' => {
          'module' => 'DataCycleCore::DcImportDataHelperTransform',
          'method' => 'suffixed'
        }
      }
      utility = DcImportDataHelperDummyUtilityObject.new(merged, dummy_source)
      data_hash = { 'external_system_data' => [{ 'identifier' => 'old' }, { 'identifier' => 'keep' }] }

      SUBJECT.send(:transform_external_system_data!, {}, data_hash, utility)

      assert_equal ['mapped_x', 'keep_x'], data_hash['external_system_data'].pluck('identifier')
    end

    test 'transform_external_system_data! removes foreign system data when import is disabled' do
      utility = DcImportDataHelperDummyUtilityObject.new({}, dummy_source(identifier: 'keep-id', name: 'Keep'))
      data_hash = { 'external_system_data' => [{ 'identifier' => 'keep-id' }, { 'identifier' => 'drop-id' }] }

      SUBJECT.send(:transform_external_system_data!, {}, data_hash, utility)

      assert_equal ['keep-id'], data_hash['external_system_data'].pluck('identifier')
    end

    test 'transform_external_system_data! transforms no identifier when import is disabled and nothing is foreign' do
      merged = {
        'external_system_identifier_transformation' => {
          'module' => 'DataCycleCore::DcImportDataHelperTransform',
          'method' => 'suffixed'
        }
      }
      utility = DcImportDataHelperDummyUtilityObject.new(merged, dummy_source(identifier: 'keep-id', name: 'Keep'))
      data_hash = { 'external_system_data' => [{ 'identifier' => 'keep-id' }] }

      SUBJECT.send(:transform_external_system_data!, {}, data_hash, utility)

      assert_equal ['keep-id'], data_hash['external_system_data'].pluck('identifier')
    end

    test 'pre_process_data applies whitelist, blacklist and processors' do
      config = {
        before: {
          whitelist: [['name'], ['external_key']],
          blacklist: [['drop']],
          processors: [{ module: 'DataCycleCore::DcImportDataHelperProcessor', method: ['tag', 'missing_method'] }]
        }
      }
      raw_data = { 'name' => 'N', 'external_key' => 'K', 'drop' => 'x', 'extra' => 'y' }

      result = SUBJECT.send(:pre_process_data, raw_data:, config:, utility_object: utility_object('ifdh_pre'))

      assert result['tagged']
      assert_nil result['extra']
      assert_nil result['drop']
      assert_equal 'N', result['name']
    end

    test 'post_process_data applies whitelist, blacklist and processors' do
      config = {
        after: {
          whitelist: [['name'], ['external_key']],
          blacklist: [['drop']],
          processors: [{ module: 'DataCycleCore::DcImportDataHelperProcessor', method: ['tag', 'missing_method'] }]
        }
      }
      data = { 'name' => 'N', 'external_key' => 'K', 'drop' => 'x', 'extra' => 'y' }

      result = SUBJECT.send(:post_process_data, data:, config:, utility_object: utility_object('ifdh_post'))

      assert result['tagged']
      assert_nil result['extra']
      assert_equal 'N', result['name']
    end

    test 'primary_system_priority_list resolves a module/method hash configuration' do
      config = {
        primary_system_priority: {
          module: 'DataCycleCore::DcImportDataHelperPriorityProvider',
          method: 'list'
        }
      }

      assert_equal ['system-a', 'system-b'], SUBJECT.send(:primary_system_priority_list, config)
    end

    test 'mongo_external_id prefers the key written at download time' do
      assert_equal 'dc-1', SUBJECT.mongo_external_id({ 'dc_external_id' => 'dc-1', 'external_id' => 'ext-1', 'id' => 'id-1' })
      assert_equal 'ext-1', SUBJECT.mongo_external_id({ 'external_id' => 'ext-1', 'id' => 'id-1' })
      assert_equal 'id-1', SUBJECT.mongo_external_id({ 'id' => 'id-1' })
      assert_nil SUBJECT.mongo_external_id({})
      assert_nil SUBJECT.mongo_external_id(nil)
    end

    test 'instrument_import_failure publishes the failure notification' do
      captured = []
      utility = DcImportDataHelperDummyUtilityObject.new({}, dummy_source)
      template = Struct.new(:template_name).new('Artikel')

      ActiveSupport::Notifications.stub(:instrument, ->(name, payload) { captured << [name, payload] }) do
        SUBJECT.instrument_import_failure(
          exception: StandardError.new('boom'),
          utility_object: utility,
          data: { 'external_key' => 'ek-1' },
          raw_data: { 'id' => 'rid-1' },
          template:
        )
      end

      assert_equal 'object_import_failed.datacycle', captured.first.first
      assert_equal 'ek-1', captured.first.last[:item_id]
    end

    # ---- content paths ----

    test 'add_external_system_data! upserts external system syncs' do
      content = create_content('Artikel', { name: 'ESD Artikel' })
      object = utility_object('ifdh_esd')
      data = {
        'external_key' => 'esd-1',
        'external_system_data' => [{ 'identifier' => 'ifdh-sync-target', 'external_key' => 'tgt-1', 'sync_type' => 'duplicate' }]
      }

      result = SUBJECT.add_external_system_data!(content:, data:, step_config: {}, utility_object: object, update: true)

      assert result
      assert DataCycleCore::ExternalSystemSync.exists?(syncable_id: content.id, external_key: 'tgt-1')
    end

    test 'process_syncs adds external system data to an existing thing' do
      content = create_content('Artikel', { name: 'Sync Artikel' })
      object = utility_object('ifdh_syncs')
      raw_data = {
        'id' => content.id,
        'external_key' => content.id,
        'external_system_data' => [{ 'identifier' => 'ifdh-other-system', 'external_key' => 'other-1' }]
      }

      result = SUBJECT.process_syncs(
        utility_object: object,
        raw_data:,
        transformation: ->(data) { data },
        default: { template: 'Artikel' },
        config: { 'import_external_system_data' => true }
      )

      assert_equal content.id, result.id
      assert DataCycleCore::ExternalSystemSync.exists?(syncable_id: content.id, external_key: 'other-1')
    end

    test 'self_primary? returns true for local content claimed as primary by the current instance' do
      content = create_content('Artikel', { name: 'SP Local' })
      object = utility_object('ifdh_sp1')
      data = { 'external_key' => 'sp-1', 'external_system_data' => [{ 'identifier' => 'this-dc-instance', 'primary' => true }] }
      step_config = { 'current_instance_identifiers' => ['this-dc-instance'] }.with_indifferent_access

      assert SUBJECT.send(:self_primary?, content:, utility_object: object, data:, step_config:)
    end

    test 'self_primary? restores content owned by the current system back to local' do
      content = create_content('Artikel', { name: 'SP Restore', dc_mongo_collection: 'places', dc_mongo_key: 'doc-1' })
      object = utility_object('ifdh_sp2')
      content.update_columns(external_source_id: object.external_source.id, external_key: 'mine-1')
      data = { 'external_key' => 'sp-2', 'external_system_data' => [{ 'identifier' => 'this-dc-instance', 'primary' => true }] }
      step_config = { 'current_instance_identifiers' => ['this-dc-instance'] }.with_indifferent_access

      result = SUBJECT.send(:self_primary?, content: content.reload, utility_object: object, data:, step_config:)

      assert result
      assert_nil content.reload.external_source_id
      assert_nil content.dc_mongo_key
    end

    test 'update_allowed? returns false when a foreign system may not take over as primary' do
      foreign = DataCycleCore::ExternalSystem.create!(name: 'IFDH Foreign', identifier: 'ifdh-foreign')
      content = create_content('Artikel', { name: 'UA Foreign' })
      content.update_columns(external_source_id: foreign.id, external_key: 'f-1')
      object = utility_object('ifdh_ua1')
      data = { 'external_key' => 'ua-1', 'external_system_data' => [] }

      assert_not SUBJECT.send(
        :update_allowed?,
        content: content.reload,
        utility_object: object,
        data:,
        step_config: {}.with_indifferent_access,
        step_label: 'step'
      )
    end

    test 'update_allowed? returns false when the primary key may not change' do
      content = create_content('Artikel', { name: 'UA Key' })
      object = utility_object('ifdh_ua2')
      content.update_columns(external_source_id: object.external_source.id, external_key: 'orig-key')
      data = { 'external_key' => 'new-key', 'external_system_data' => [] }

      assert_not SUBJECT.send(
        :update_allowed?,
        content: content.reload,
        utility_object: object,
        data:,
        step_config: {}.with_indifferent_access,
        step_label: 'step'
      )
    end

    test 'process_step creates content and touches the external hash on identical re-import' do
      object = utility_object('ifdh_step')
      args = {
        utility_object: object,
        raw_data: { 'external_key' => 'step-1', 'name' => 'Step Artikel' },
        transformation: ->(data) { data },
        default: { template: 'Artikel' },
        config: {}
      }

      content = SUBJECT.process_step(**args)

      assert_predicate content, :persisted?
      assert_equal 'step-1', content.external_key

      again = SUBJECT.process_step(**args)

      assert_equal content.id, again.id
    end

    test 'process_step stores the mongo key the raw data was downloaded under' do
      content = mongo_sourced_artikel('mk-1', source_type: 'ifdh_mongo_key')

      assert_equal 'doc-1', content.dc_mongo_key
    end

    # The publisher Organization a whole data hub shares reaches process_step once per parent
    # document, each handing its own key down - ImportFunctionsDataHelper#process_step says what
    # hashing that key cost.
    test 'process_step skips a re-import differing only in the mongo key handed down' do
      object = utility_object('ifdh_shared_nested')
      args = lambda { |document_key|
        {
          utility_object: object,
          raw_data: { 'dc_external_id' => document_key, 'external_key' => 'sn-1', 'name' => 'SN Artikel' },
          transformation: ->(data) { data },
          default: { template: 'Artikel' },
          config: {}
        }
      }

      content = SUBJECT.process_step(**args.call('doc-1'))
      again = SUBJECT.process_step(**args.call('doc-2'))

      assert_equal content.id, again.id
      assert_equal 'doc-1', again.dc_mongo_key
    end

    # Content::DataHash#no_content_change? says why a second document of the same key is no change.
    test 'set_data_hash keeps a content untouched when only its mongo source would move' do
      content = mongo_sourced_artikel('ms-1')
      updated_at = content.updated_at
      cache_valid_since = content.cache_valid_since

      assert content.set_data_hash(data_hash: { 'dc_mongo_collection' => 'publishers', 'dc_mongo_key' => 'doc-2' })

      content.reload

      assert_equal ['authors', 'doc-1'], [content.dc_mongo_collection, content.dc_mongo_key]
      assert_equal updated_at, content.updated_at
      assert_equal cache_valid_since, content.cache_valid_since
    end

    test 'set_data_hash fills a cleared mongo source' do
      content = mongo_sourced_artikel('ms-2')
      content.clear_mongo_source

      content.set_data_hash(data_hash: { 'dc_mongo_collection' => 'publishers', 'dc_mongo_key' => 'doc-2' })

      assert_equal 'doc-2', content.reload.dc_mongo_key
    end

    test 'set_data_hash writes the new primary document after a primary key change' do
      content = mongo_sourced_artikel('ms-4')

      content.change_primary_system(@external_source, 'ms-4b')

      assert_equal 'doc-1', DataCycleCore::Thing.find(content.id).dc_mongo_key, 'an unsaved switch keeps the stored pointer'

      content.set_data_hash(data_hash: { 'dc_mongo_collection' => 'authors', 'dc_mongo_key' => 'doc-4' })

      assert_equal 'doc-4', content.reload.dc_mongo_key
    end

    test 'set_data_hash moves the mongo source along with a real change' do
      content = mongo_sourced_artikel('ms-3')

      content.set_data_hash(data_hash: { 'name' => 'MS Artikel neu', 'dc_mongo_key' => 'doc-3' })

      content.reload

      assert_equal 'MS Artikel neu', content.name
      assert_equal 'doc-3', content.dc_mongo_key
    end

    test 'process_step passes the cache opt-out of the step on to the save' do
      object = utility_object('ifdh_opt_out')
      import = ->(name, config) { SUBJECT.process_step(utility_object: object, raw_data: { 'external_key' => 'oo-1', 'name' => name }, transformation: ->(data) { data }, default: { template: 'POI' }, config:) }
      content = import.call('Opt-out POI', {})
      # without a content rendering it, the save enqueues nothing that could carry the opt-out
      create_content('Tour', { name: 'Opt-out Tour', waypoint: [content.id] })
      enqueued = []

      DataCycleCore::Content::RelatedWebhooks.stub(:enqueue, ->(_ids, _system_names, **kwargs) { enqueued << kwargs[:invalidate] }) do
        import.call('Opt-out POI renamed', { 'invalidate_related_cache' => false })
        import.call('Opt-out POI renamed again', {})
      end

      assert_equal [false, true], enqueued
    end

    test 'create_or_update_content reloads existing content on a template mismatch' do
      object = utility_object('ifdh_mismatch')
      existing = SUBJECT.process_step(
        utility_object: object,
        raw_data: { 'external_key' => 'mm-1', 'name' => 'MM Artikel' },
        transformation: ->(data) { data },
        default: { template: 'Artikel' },
        config: {}
      )
      event_template = SUBJECT.send(:load_template, 'Event')

      result = SUBJECT.create_or_update_content(
        utility_object: object,
        template: event_template,
        data: { 'external_key' => 'mm-1', 'name' => 'MM Event' },
        config: {}
      )

      assert_equal existing.id, result.id
    end

    # #50337: a payload from an instance running the old sync_api serializer carries `asset => nil`,
    # which would destroy the content's local Asset. An asset the import actually supplies (via
    # Functions.local_asset) still has to get through.
    test 'drop_blank_assets removes a blank asset but keeps a supplied one' do
      template = SUBJECT.send(:load_template, 'Bild')
      data = { 'name' => 'Bild', 'asset' => nil }.with_indifferent_access

      assert_equal ['name'], SUBJECT.drop_blank_assets(data, template).keys

      data['asset'] = 'e4d9de1c-4d1e-4e42-9d0e-0a5a1a7bd3f0'

      assert_equal data, SUBJECT.drop_blank_assets(data, template)
    end
  end
end
