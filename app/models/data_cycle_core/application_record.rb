# frozen_string_literal: true

module DataCycleCore
  class ApplicationRecord < ActiveRecord::Base
    self.abstract_class = true

    include Common::ByOrderedValues
    include Common::UiExtensions
    include Common::AsJsonExtension
    include Common::LocalePriority

    # Runs the block in a transaction that holds PostgreSQL's advisory lock on namespace and key, so
    # that a second caller with the same pair waits until the first one's transaction ends - the
    # outermost one, where the caller has one open already.
    #
    # @param namespace [String] keeps the locks of two callers apart, e.g. their class name
    # @param key [String] e.g. an email or a workflow id
    # @return [Object] what the block returns
    def self.one_at_a_time(namespace, key)
      transaction do
        connection.execute(sanitize_sql_array(['SELECT pg_advisory_xact_lock(hashtext(?), hashtext(?))', namespace, key]))
        yield
      end
    end
  end
end
