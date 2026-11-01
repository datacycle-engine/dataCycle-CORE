# frozen_string_literal: true

module DataCycleCore
  module Common
    # Changes settings of the database session for the length of a block, for work that cannot run
    # in one transaction and so cannot use SET LOCAL (VACUUM, CREATE INDEX CONCURRENTLY, a migration
    # without a DDL transaction). database.yml applies its `variables:`, `statement_timeout: 1min`
    # among them, when a connection opens, so RESET would restore the server default - no timeout at
    # all: each setting gets back the value it had before the block.
    module SessionSettings
      class << self
        # @param connection [ActiveRecord::ConnectionAdapters::PostgreSQLAdapter]
        # @param settings [Hash{Symbol => String, Integer}] e.g. statement_timeout: 0
        # @yieldparam connection [ActiveRecord::ConnectionAdapters::PostgreSQLAdapter]
        def with(connection, **settings)
          current = settings.keys.map { |name| "current_setting(#{connection.quote(name.to_s)}) AS #{connection.quote_column_name(name)}" }
          previous = connection.select_one("SELECT #{current.join(', ')}")
          apply(connection, settings)

          yield connection
        ensure
          # nil when the connection or the SELECT above failed, and restoring would mask that error
          apply(connection, previous) if previous
        end

        private

        def apply(connection, settings)
          connection.execute(settings.map { |name, value| "SET #{name} = #{connection.quote(value.to_s)}" }.join('; '))
        end
      end
    end
  end
end
