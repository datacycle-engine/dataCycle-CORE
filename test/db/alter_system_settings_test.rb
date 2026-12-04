# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # A migration must not set a server setting with ALTER SYSTEM; where such a setting goes instead:
  # guides/overview.md, "How to write a migration". The test reads the migrations, not pg_file_settings:
  # postgresql.auto.conf belongs to the whole server, where a test database set up from an older core
  # ref writes the 2020 values back, whatever this database's own migrations did.
  class AlterSystemSettingsTest < DataCycleCore::TestCases::ActiveSupportTestCase
    test 'no migration but 20201103120727 sets a server setting with ALTER SYSTEM' do
      migrations = Dir.glob('db/{migrate,data_migrate}/*.rb', base: DataCycleCore::Engine.root)
      setting = migrations.select { |path| DataCycleCore::Engine.root.join(path).read.match?(/ALTER\s+SYSTEM\s+SET\b/i) }

      # 20261203130918_reset_autovacuum_system_settings takes the four values out again
      assert_equal ['db/migrate/20201103120727_update_all_auto_vacuum_values.rb'], setting
    end
  end
end
