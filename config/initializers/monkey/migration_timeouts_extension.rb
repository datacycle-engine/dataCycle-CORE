# frozen_string_literal: true

raise 'ActiveRecord::Migrator#execute_migration_in_transaction is no longer available, check patch!' unless ActiveRecord::Migrator.private_method_defined?(:execute_migration_in_transaction)

module DataCycleCore
  # Runs every migration, schema and data alike, without the `statement_timeout: 1min` that
  # database.yml sets on each connection: a rewrite of a big table outlasts it in production.
  # That timeout was also the only bound on lock waits while `web` keeps writing during a deploy,
  # so LOCK_TIMEOUT takes over that role. Both are session settings applied around the DDL
  # transaction rather than SET LOCAL inside it, so they hold in a `disable_ddl_transaction!`
  # migration too, and both get their previous values back after each migration, even where the
  # migration changed one of them itself.
  module MigrationTimeoutsExtension
    LOCK_TIMEOUT = '1min'

    private

    def execute_migration_in_transaction(migration)
      DataCycleCore::Common::SessionSettings.with(connection, statement_timeout: 0, lock_timeout: LOCK_TIMEOUT) { super }
    end
  end
end

ActiveRecord::Migrator.prepend(DataCycleCore::MigrationTimeoutsExtension)
