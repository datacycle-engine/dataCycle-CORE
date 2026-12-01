# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Generic
    module Common
      class ImportDataTest < DataCycleCore::TestCases::ActiveSupportTestCase
        before(:all) do
          @deleting_system = DataCycleCore::ExternalSystem.find_by(identifier: 'local-system')
          @other_system = DataCycleCore::ExternalSystem.find_by(identifier: 'remote-system')
          @utility_object = Struct.new(:external_source).new(@deleting_system)
        end

        def sync(system, sync_type, external_key, syncable_id = SecureRandom.uuid)
          DataCycleCore::ExternalSystemSync.create!(external_system_id: system.id, sync_type:, external_key:, syncable_type: 'DataCycleCore::Thing', syncable_id:)
        end

        test 'remove_syncs_of_deleted_keys removes the duplicate and import syncs of the keys and keeps every other sync' do
          removed = [sync(@deleting_system, 'duplicate', 'gone-1'), sync(@deleting_system, 'import', 'gone-2')]
          kept = [
            sync(@deleting_system, 'export', 'gone-1'),
            sync(@deleting_system, 'link', 'gone-1'),
            sync(@deleting_system, 'duplicate', 'still-delivered'),
            sync(@other_system, 'duplicate', 'gone-1')
          ]

          ImportFunctions.stub(:refresh_contents, nil) do
            ImportFunctions.remove_syncs_of_deleted_keys(keys: ['gone-1', 'gone-2'], handled: nil, utility_object: @utility_object, invalidate_related_cache: true)
          end

          assert_empty(DataCycleCore::ExternalSystemSync.where(id: removed))
          assert_equal(kept.size, DataCycleCore::ExternalSystemSync.where(id: kept).count)
        end

        test 'remove_syncs_of_deleted_keys refreshes the owners of the removed syncs except the handled content and passes the opt-out on' do
          handled, changed = Array.new(2) { SecureRandom.uuid }
          [handled, changed].each { |syncable_id| sync(@deleting_system, 'duplicate', 'gone', syncable_id) }
          refreshes = []

          ImportFunctions.stub(:refresh_contents, ->(ids:, invalidate_related_cache:, **) { refreshes << [ids, invalidate_related_cache] }) do
            ImportFunctions.remove_syncs_of_deleted_keys(keys: 'gone', handled:, utility_object: @utility_object, invalidate_related_cache: false)
          end

          assert_equal([[[changed], false]], refreshes)
        end
      end
    end
  end
end
