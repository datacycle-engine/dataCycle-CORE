# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class MigrationTimeoutsExtensionTest < DataCycleCore::TestCases::ActiveSupportTestCase
    TIMEOUTS_SQL = "SELECT current_setting('statement_timeout'), current_setting('lock_timeout')"

    class ProbeMigration < ActiveRecord::Migration[8.1]
      attr_reader :timeouts

      def initialize(version, own_lock_timeout: nil)
        super('ProbeMigration', version)
        @own_lock_timeout = own_lock_timeout
      end

      def up
        @timeouts = select_rows(TIMEOUTS_SQL).first
        execute("SET lock_timeout = #{quote(@own_lock_timeout)}") if @own_lock_timeout
      end
    end

    test 'runs a migration without statement_timeout and with the lock_timeout' do
      migration = ProbeMigration.new(1)
      run_migration(migration)

      assert_equal ['0', MigrationTimeoutsExtension::LOCK_TIMEOUT], migration.timeouts
    end

    test 'a lock_timeout a migration sets for its session ends with the migration' do
      before = session_timeouts

      run_migration(ProbeMigration.new(2, own_lock_timeout: '5min'))

      assert_equal before, session_timeouts
    end

    private

    def run_migration(migration)
      pool = ActiveRecord::Base.connection_pool
      migration.suppress_messages do
        ActiveRecord::Migrator.new(:up, [migration], pool.schema_migration, pool.internal_metadata, migration.version).run
      end
    end

    def session_timeouts
      ActiveRecord::Base.connection.select_rows(TIMEOUTS_SQL).first
    end
  end
end
