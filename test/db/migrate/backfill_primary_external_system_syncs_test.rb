# frozen_string_literal: true

require 'test_helper'
require DataCycleCore::Engine.root.join('db', 'migrate', '20261201083533_add_local_key_to_things')
require DataCycleCore::Engine.root.join('db', 'migrate', '20261201083534_add_primary_flag_to_external_system_syncs')
require DataCycleCore::Engine.root.join('db', 'migrate', '20261201083535_backfill_primary_external_system_syncs')
require DataCycleCore::Engine.root.join('db', 'migrate', '20261201083536_drop_external_source_columns_from_things')

module DataCycleCore
  # The old code serves from the backfill until the drop. The test schema is past the drop, so each test
  # rolls the drop back, which restores the columns from the primary syncs, writes in SQL what the old
  # code sends there, and drops the columns again. No model loads its columns in between, and a
  # reset_column_information would leave the Thing::Container that Feature::Container caches without
  # attribute methods: its template_name then recurses through Content#method_missing.
  class BackfillPrimaryExternalSystemSyncsTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @system = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'Window-Origin') { |s| s.identifier = 'window-origin' }
      @other_system = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'Window-Other') { |s| s.identifier = 'window-other' }
    end

    # WebhookJob#init_external_sync asks external_system_sync_by_system for the export sync, which falls
    # back to any sync of the system, and the export's answer then writes the key it got back
    # (add_external_system_data(system, data, 'success', 'export', 'REMOTE-ID', false)).
    test "a push of the old code to the system a content is imported from leaves the content's origin" do
      content = imported_content(@system, 'U-KEY')

      during_the_deploy do
        execute "UPDATE external_system_syncs SET sync_type = 'export', updated_at = now() WHERE syncable_id = #{quote(content.id)} AND external_system_id = #{quote(@system.id)}"
        execute "UPDATE external_system_syncs SET external_key = 'REMOTE-ID', status = 'success', updated_at = now() WHERE syncable_id = #{quote(content.id)} AND external_system_id = #{quote(@system.id)} AND sync_type = 'export'"
      end

      assert_equal [[@system.id, 'U-KEY', 'import']], syncs(content.id, primary: true)
      assert_equal [[@system.id, 'REMOTE-ID', 'export']], syncs(content.id, primary: false)
      assert_equal content.id, DataCycleCore::Thing.find_by(external_source_id: @system.id, external_key: 'U-KEY')&.id
    end

    # switch_primary_external_system keeps the origin it replaces through add_external_system_data(...,
    # 'duplicate', key), which falls back to the sync with the origin's system and key, then writes the
    # columns and destroys the import sync it promotes.
    test 'a promote of the old code keeps the origin it replaces as a duplicate' do
      content = imported_content(@system, 'T-OLD')
      import = DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system: @other_system, external_key: 'T-NEW', sync_type: 'import', status: 'success')

      during_the_deploy do
        execute "UPDATE external_system_syncs SET sync_type = 'duplicate', updated_at = now() WHERE syncable_id = #{quote(content.id)} AND external_system_id = #{quote(@system.id)} AND external_key = 'T-OLD'"
        execute "UPDATE things SET external_source_id = #{quote(@other_system.id)}, external_key = 'T-NEW', cache_valid_since = now() WHERE id = #{quote(content.id)}"
        execute "DELETE FROM external_system_syncs WHERE id = #{quote(import.id)}"
      end

      assert_equal [[@other_system.id, 'T-NEW', 'import']], syncs(content.id, primary: true)
      assert_equal [[@system.id, 'T-OLD', 'duplicate']], syncs(content.id, primary: false)
    end

    # The rollback serves the old code again, and the drop runs again once it is fixed.
    test 'what the old code writes after a rollback of the drop keeps its origin at the next drop' do
      changed = imported_content(@system, 'KEY-1')
      created = nil

      during_the_deploy do
        execute "UPDATE things SET external_key = 'KEY-2' WHERE id = #{quote(changed.id)}"
        created = ActiveRecord::Base.connection.select_value("INSERT INTO things (template_name, external_source_id, external_key) VALUES ('Artikel', #{quote(@system.id)}, 'KEY-3') RETURNING id")
      end

      assert_equal [[@system.id, 'KEY-2', 'import']], syncs(changed.id, primary: true)
      assert_equal [[@system.id, 'KEY-3', 'import']], syncs(created, primary: true)
    end

    # PL/pgSQL resolves a body on its first call, so a body naming a function the concepts cut dropped
    # (to_classification_content_history) would migrate and fail only at the next history write.
    test 'a content writes its history on either side of the drop' do
      content = imported_content(@system, 'HISTORY-KEY')
      origin_histories = DataCycleCore::Thing::History.where(thing_id: content.id, external_source_id: @system.id, external_key: 'HISTORY-KEY')

      assert_difference -> { origin_histories.count }, 2 do
        during_the_deploy { content.to_history }
        content.to_history
      end
    end

    # The backfill's copy has no way back (its down raises). The test starts it from what the old code
    # leaves: origins in the columns only, one of them matching a sync its content holds already, and a
    # key without a system written after AddLocalKeyToThings' copy.
    test 'the backfill gives each origin in the columns one primary sync' do
      keyed = imported_content(@system, 'BACKFILL-KEYED')
      keyless = imported_content(@system, nil)
      matched = imported_content(@other_system, 'BACKFILL-MATCHED')
      matched_sync_id = matched.primary_external_system_sync.id
      local = create_content('Artikel', { name: "Window #{SecureRandom.hex(4)}" })
      backfill = BackfillPrimaryExternalSystemSyncs.new

      during_the_deploy do
        backfill.drop_window_triggers
        execute "DELETE FROM external_system_syncs WHERE is_primary AND syncable_id IN (#{quote(keyed.id)}, #{quote(keyless.id)})"
        execute "UPDATE external_system_syncs SET is_primary = false, sync_type = 'duplicate' WHERE id = #{quote(matched_sync_id)}"
        execute "UPDATE things SET external_key = 'BACKFILL-LOCAL' WHERE id = #{quote(local.id)}"
        backfill.up
      end

      assert_equal [[@system.id, 'BACKFILL-KEYED', 'import']], syncs(keyed.id, primary: true)
      assert_equal [[@system.id, nil, 'import']], syncs(keyless.id, primary: true)
      assert_equal [matched_sync_id], DataCycleCore::ExternalSystemSync.where(syncable_id: matched.id).pluck(:id)
      assert_equal [[@other_system.id, 'BACKFILL-MATCHED', 'import']], syncs(matched.id, primary: true)
      assert_empty syncs(local.id, primary: true)
      assert_equal 'BACKFILL-LOCAL', DataCycleCore::Thing.where(id: local.id).pick(:local_key)
    end

    # The index steps run CONCURRENTLY, which the transaction around each test class refuses; every
    # test database's setup runs them.
    test 'a rollback of the local key hands a key without a system back to the column, and up takes it again' do
      local = create_content('Artikel', { name: "Window #{SecureRandom.hex(4)}" })
      local.update_columns(local_key: 'LOCAL-KEY')
      migration = AddLocalKeyToThings.new
      moved_back = nil

      during_the_deploy do
        migration.stub(:add_index, nil) do
          migration.stub(:remove_index, nil) do
            migration.down
            moved_back = ActiveRecord::Base.connection.select_value("SELECT external_key FROM things WHERE id = #{quote(local.id)}")
            execute "UPDATE things SET external_key = 'LOCAL-KEY-2' WHERE id = #{quote(local.id)}"
            migration.up
          end
        end
      end

      assert_equal 'LOCAL-KEY', moved_back
      assert_equal 'LOCAL-KEY-2', DataCycleCore::Thing.where(id: local.id).pick(:local_key)
    end

    # The triggers the rollback of the drop brings back read is_primary.
    test 'a rollback of the primary flag after one of the drop takes the triggers along' do
      ActiveRecord::Migration.suppress_messages do
        DropExternalSourceColumnsFromThings.new.down
        AddPrimaryFlagToExternalSystemSyncs.new.down
      end

      assert_empty ActiveRecord::Base.connection.select_values("SELECT tgname FROM pg_trigger WHERE tgname IN ('mirror_things_origin_trigger', 'release_claimed_primary_trigger')")
      assert ActiveRecord::Base.connection.select_value("INSERT INTO things (template_name, external_source_id, external_key) VALUES ('Artikel', #{quote(@system.id)}, 'KEY-4') RETURNING id")
    end

    private

    def imported_content(system, key)
      content = create_content('Artikel', { name: "Window #{SecureRandom.hex(4)}" })
      content.update!(external_source_id: system.id, external_key: key)
      content
    end

    def during_the_deploy
      ActiveRecord::Migration.suppress_messages do
        DropExternalSourceColumnsFromThings.new.down
        yield
        DropExternalSourceColumnsFromThings.new.up
      end
    end

    # @return [Array<Array>] system, key and sync_type of the content's syncs
    def syncs(content_id, primary:)
      DataCycleCore::ExternalSystemSync
        .where(syncable_id: content_id, syncable_type: 'DataCycleCore::Thing', is_primary: primary)
        .order(:sync_type, :external_key)
        .pluck(:external_system_id, :external_key, :sync_type)
    end

    def execute(sql)
      ActiveRecord::Base.connection.execute(sql)
    end

    def quote(value)
      ActiveRecord::Base.connection.quote(value)
    end
  end
end
