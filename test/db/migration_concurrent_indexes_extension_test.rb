# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Postgres builds no index concurrently inside a transaction, so this class runs outside the one
  # ActiveSupportTestCase wraps around each class, on a table it creates and drops itself.
  class MigrationConcurrentIndexesExtensionTest < ActiveSupport::TestCase
    self.use_transactional_tests = false

    TABLE = 'concurrent_index_probes'
    INDEX = 'index_concurrent_index_probes_on_value'
    LOCK_TIMEOUT_SQL = "SELECT current_setting('lock_timeout')"

    class ProbeMigration < ActiveRecord::Migration[8.1]
      attr_reader :build_lock_timeout, :drop_lock_timeout

      def add_index(...)
        @build_lock_timeout = connection.select_value(LOCK_TIMEOUT_SQL)
        super
      end

      def remove_index(...)
        @drop_lock_timeout = connection.select_value(LOCK_TIMEOUT_SQL)
        super
      end
    end

    setup do
      connection.create_table(TABLE, id: false) { |t| t.integer :value }
    end

    teardown do
      connection.drop_table(TABLE, if_exists: true)
    end

    test 'builds the index with its own lock_timeout and restores the one before' do
      before = connection.select_value(LOCK_TIMEOUT_SQL)

      migration = migrate { |m| m.add_index_concurrently(TABLE, :value) }

      assert_equal 'valid', index_state
      assert_equal MigrationConcurrentIndexesExtension::LOCK_TIMEOUT, migration.build_lock_timeout
      assert_equal before, connection.select_value(LOCK_TIMEOUT_SQL)
    end

    test 'replaces an invalid index of the same name' do
      insert_duplicates
      assert_raises(ActiveRecord::RecordNotUnique) { connection.execute("CREATE UNIQUE INDEX CONCURRENTLY #{INDEX} ON #{TABLE} (value)") }
      assert_equal 'invalid', index_state
      connection.execute("DELETE FROM #{TABLE}")

      statements = index_statements { migrate { |m| m.add_index_concurrently(TABLE, :value, unique: true) } }

      assert_equal 'valid', index_state
      assert_equal ['DROP INDEX CONCURRENTLY', 'CREATE UNIQUE INDEX CONCURRENTLY'], statements
    end

    test 'keeps a valid index of the same name' do
      connection.add_index(TABLE, :value)
      before = index_oid

      migrate { |m| m.add_index_concurrently(TABLE, :value) }

      assert_equal before, index_oid
    end

    test 'drops the invalid index its own failed build leaves' do
      insert_duplicates

      assert_raises(ActiveRecord::RecordNotUnique) do
        migrate { |m| m.add_index_concurrently(TABLE, :value, unique: true) }
      end

      assert_nil index_state
    end

    # The session's 1s stands in for the minute MigrationTimeoutsExtension gives a migration.
    test 'raises the failed build when its remnant waits for the same writer' do
      writer = ActiveRecord::Base.connection_pool.checkout
      writer.execute('BEGIN')
      writer.execute("INSERT INTO #{TABLE} (value) VALUES (1)")

      error = DataCycleCore::Common::SessionSettings.with(connection, lock_timeout: '1s') do
        assert_raises(ActiveRecord::LockWaitTimeout) { migrate { |m| m.add_index_concurrently(TABLE, :value, lock_timeout: '1s') } }
      end

      assert_match(/\ACREATE INDEX CONCURRENTLY/, error.sql)
      assert_equal 'invalid', index_state
    ensure
      writer&.execute('ROLLBACK')
      ActiveRecord::Base.connection_pool.checkin(writer) if writer
    end

    test 'drops an index with its own lock_timeout and passes over one that is gone' do
      connection.add_index(TABLE, :value)
      migration = nil

      statements = index_statements do
        migration = migrate { |m| m.remove_index_concurrently(TABLE, :value) }
        migrate { |m| m.remove_index_concurrently(TABLE, :value) }
      end

      assert_nil index_state
      assert_equal ['DROP INDEX CONCURRENTLY'], statements
      assert_equal MigrationConcurrentIndexesExtension::LOCK_TIMEOUT, migration.drop_lock_timeout
    end

    test 'refuses to run inside a transaction' do
      connection.add_index(TABLE, :value, name: 'index_to_drop')

      connection.transaction do
        add_error = assert_raises(RuntimeError) { migrate { |m| m.add_index_concurrently(TABLE, :value) } }
        remove_error = assert_raises(RuntimeError) { migrate { |m| m.remove_index_concurrently(TABLE, name: 'index_to_drop') } }

        assert_includes add_error.message, 'disable_ddl_transaction!'
        assert_includes remove_error.message, 'disable_ddl_transaction!'
      end
    end

    private

    def migrate
      migration = ProbeMigration.new
      migration.suppress_messages { yield migration }
      migration
    end

    def connection
      ActiveRecord::Base.connection
    end

    # The head of each CREATE and DROP statement the block sends, e.g. "CREATE UNIQUE INDEX CONCURRENTLY"
    def index_statements(&)
      statements = []
      collect = ->(*, payload) { statements << payload[:sql][/\A\w+ (UNIQUE )?INDEX( CONCURRENTLY)?/] if payload[:sql].start_with?('CREATE', 'DROP') }
      ActiveSupport::Notifications.subscribed(collect, 'sql.active_record', &)
      statements
    end

    def insert_duplicates
      connection.execute("INSERT INTO #{TABLE} (value) VALUES (1), (1)")
    end

    def index_oid
      connection.select_value("SELECT to_regclass(#{connection.quote(INDEX)})::oid")
    end

    def index_state
      connection.select_value("SELECT CASE WHEN indisvalid THEN 'valid' ELSE 'invalid' END FROM pg_index WHERE indexrelid = to_regclass(#{connection.quote(INDEX)})")
    end
  end
end
