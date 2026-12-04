# frozen_string_literal: true

module DataCycleCore
  # Gives every migration add_index_concurrently and remove_index_concurrently, which build and drop
  # an index without blocking the writes `web` keeps making during a deploy. Postgres runs neither
  # statement inside a transaction, so the migration needs `disable_ddl_transaction!`.
  #
  # Both wait for the transactions using the table, a build also for every older transaction in the
  # database, and those waits count against lock_timeout: an import holds one longer than the minute
  # MigrationTimeoutsExtension allows, so they wait up to LOCK_TIMEOUT. Meanwhile only other DDL,
  # VACUUM and ANALYZE on that table queue behind them.
  module MigrationConcurrentIndexesExtension
    LOCK_TIMEOUT = '15min'

    # Builds an index with CREATE INDEX CONCURRENTLY IF NOT EXISTS, which would keep an invalid index
    # a failed or cancelled build left behind: one that no query uses, and that every write keeps up
    # once the build got far enough. So an invalid index of the same name is dropped first, a valid
    # one stays, and a build that fails tries to drop its own remnant before it raises.
    #
    # @param table [Symbol, String]
    # @param columns [Symbol, String, Array<Symbol>] as add_index takes them
    # @param lock_timeout [String] how long to wait for other transactions
    # @param options [Hash] add_index's options, e.g. name:, where:, unique:
    def add_index_concurrently(table, columns, lock_timeout: LOCK_TIMEOUT, **options)
      refuse_inside_transaction(__method__)
      name = (options.delete(:name) || connection.index_name(table, columns)).to_s

      add_index_or_drop_remnant(table, columns, lock_timeout:, name:, **options)
    end

    # Drops an index with DROP INDEX CONCURRENTLY, if it exists.
    #
    # @param table [Symbol, String]
    # @param columns [Symbol, String, Array<Symbol>, nil] as remove_index takes them
    # @param lock_timeout [String] how long to wait for other transactions
    # @param options [Hash] remove_index's options, e.g. name:
    def remove_index_concurrently(table, columns = nil, lock_timeout: LOCK_TIMEOUT, **options)
      refuse_inside_transaction(__method__)

      DataCycleCore::Common::SessionSettings.with(connection, lock_timeout:) do
        remove_index(table, columns, **options, algorithm: :concurrently, if_exists: true)
      end
    end

    private

    # Inside a transaction, CREATE or DROP INDEX CONCURRENTLY would fail and abort it, and restoring
    # lock_timeout after it would report only "current transaction is aborted".
    def refuse_inside_transaction(method)
      raise "#{method} needs disable_ddl_transaction! in its migration" if connection.transaction_open?
    end

    def add_index_or_drop_remnant(table, columns, lock_timeout:, **options)
      DataCycleCore::Common::SessionSettings.with(connection, lock_timeout:) do
        drop_index_if_invalid(table, options[:name])
        add_index(table, columns, **options, algorithm: :concurrently, if_not_exists: true)
      end
    rescue StandardError
      drop_remnant(table, options[:name])
      raise
    end

    # Runs with the minute MigrationTimeoutsExtension gives a migration, not with LOCK_TIMEOUT: a build
    # that timed out on a writer of the table leaves that writer running, and DROP INDEX CONCURRENTLY
    # waits for every transaction holding a lock on the table. If the drop times out as well, the
    # build's error is the one raised, and the next run's drop_index_if_invalid takes the remnant.
    def drop_remnant(table, name)
      drop_index_if_invalid(table, name)
    rescue StandardError => e
      say("#{name} stays invalid until the next run drops it: #{e.message}", true)
    end

    def drop_index_if_invalid(table, name)
      return if connection.indexes(table).none? { |index| index.name == name && !index.valid? }

      remove_index(table, name:, algorithm: :concurrently)
    end
  end
end

ActiveRecord::Migration.include(DataCycleCore::MigrationConcurrentIndexesExtension)
