# frozen_string_literal: true

module DataCycleCore
  class Embedding < ApplicationRecord
    # pgvector refuses an hnsw index above this many dimensions. A longer vector is refused by the
    # embedding gem's Vectorization and, as a similarity source, by EmbeddingSimilarity.
    MAX_HNSW_DIMENSIONS = 2000
    VECTOR_INDEX_PREFIX = 'index_embeddings_hnsw_'
    # What database.yml sets hnsw.iterative_scan to, under `variables:` (#iterative_scan_enabled?):
    # relaxed_order rather than strict_order, whose exact order the top-k subquery does not need.
    ITERATIVE_SCAN = 'relaxed_order'

    # Raised by #create_vector_indexes! while #iterative_scan_enabled? is false.
    class IterativeScanDisabled < StandardError; end

    has_neighbors :embedding

    belongs_to :thing, inverse_of: :embeddings
    belongs_to :external_system, inverse_of: :embeddings

    class << self
      # One partial HNSW index per vector space - external system and vector length - for the
      # cosine distance EmbeddingSimilarity orders by (#49844).
      #
      # Per space rather than per length: a text and an image space of the same model share a
      # length (768), so an index per length would make every query of one space walk the other
      # space's vectors and discard them, and a retired space could not be dropped on its own.
      #
      # Not a migration: `embedding` is a dimensionless `vector` column, so an index needs a cast
      # to a concrete length, and which spaces exist depends on the models an installation
      # configured. The cast and the WHERE are repeated verbatim by
      # EmbeddingSimilarity#nearest_thing_ids_sql - a differently spelled expression is a different
      # index key and would not be used.
      #
      # @param external_system_id [String] the space's external system
      # @param dimensions [Integer] the space's vector length
      # @raise [ArgumentError] for an id that is not a uuid, since the DDL carries it as a literal
      # @return [String]
      def vector_index_statement(external_system_id, dimensions, concurrently: true)
        external_system_id = uuid!(external_system_id)
        dimensions = Integer(dimensions)

        <<~SQL.squish
          CREATE INDEX #{'CONCURRENTLY ' if concurrently}IF NOT EXISTS #{vector_index_name(external_system_id, dimensions)}
          ON embeddings USING hnsw ((embedding::vector(#{dimensions})) vector_cosine_ops)
          WHERE external_system_id = '#{external_system_id}' AND dimensions = #{dimensions}
        SQL
      end

      # The vector spaces present in the table, without the lengths pgvector cannot index.
      #
      # @return [Array<Array(String, Integer)>] [external_system_id, dimensions] pairs
      def indexable_spaces
        where.not(embedding: nil)
          .where(dimensions: ..MAX_HNSW_DIMENSIONS)
          .distinct
          .reorder(:external_system_id, :dimensions)
          .pluck(:external_system_id, :dimensions)
      end

      # Builds one index per space of #indexable_spaces, dropping the #invalid_vector_indexes first
      # so that they are built again. A project's database.yml gets hnsw.iterative_scan from core's
      # template (dc:upgrade).
      #
      # @param concurrently [Boolean] false only where the caller is inside a transaction, which
      #   CREATE INDEX CONCURRENTLY cannot be
      # @return [Array<String>] the index names created or already present
      # @raise [IterativeScanDisabled] while #iterative_scan_enabled? is false
      def create_vector_indexes!(concurrently: true)
        unless iterative_scan_enabled?
          raise IterativeScanDisabled, "hnsw.iterative_scan is not #{ITERATIVE_SCAN} on this connection, so an index would cut every " \
                                       'similarity query to hnsw.ef_search (40) neighbours - add ' \
                                       "`hnsw.iterative_scan: #{ITERATIVE_SCAN}` under `variables:` in config/database.yml first."
        end

        invalid_vector_indexes.each { |name| drop_vector_index!(name, concurrently:) }

        indexable_spaces.map do |external_system_id, dimensions|
          connection.execute(vector_index_statement(external_system_id, dimensions, concurrently:))
          vector_index_name(external_system_id, dimensions)
        end
      end

      # The indexes of one space, for a space being retired after a provider switch
      # (datacycle:feature:embedding:delete_embeddings in the embedding gem).
      #
      # @param external_system_id [String] the retired space's external system
      # @return [Array<String>] the index names dropped
      def drop_vector_indexes!(external_system_id, concurrently: true)
        names = connection.select_values(sanitize_sql_array([<<~SQL.squish, "#{vector_index_prefix(external_system_id)}%"]))
          SELECT indexname FROM pg_indexes WHERE tablename = 'embeddings' AND indexname LIKE ? ORDER BY indexname
        SQL

        names.each { |name| drop_vector_index!(name, concurrently:) }
      end

      # Index rows Postgres marked invalid, which happens when CREATE INDEX CONCURRENTLY fails
      # part way through. The planner never uses one and IF NOT EXISTS skips it on a later run, so
      # its space would stay on sequential scans with nothing saying so.
      # @return [Array<String>]
      def invalid_vector_indexes
        connection.select_values(<<~SQL.squish)
          SELECT c.relname FROM pg_class c
          JOIN pg_index i ON i.indexrelid = c.oid
          WHERE i.indisvalid = false AND c.relname LIKE '#{VECTOR_INDEX_PREFIX}%'
        SQL
      end

      # The full system uuid rather than a prefix of it: a shared prefix would give two spaces one
      # name, and IF NOT EXISTS would then silently skip the second index. 59 characters, within
      # Postgres' 63.
      #
      # @return [String] the index name, also what #create_vector_indexes! reports
      def vector_index_name(external_system_id, dimensions)
        "#{vector_index_prefix(external_system_id)}#{Integer(dimensions)}"
      end

      # Whether HNSW scans on this connection continue past their candidate list. Without it a
      # top-1000 query answers at most hnsw.ef_search (40) rows, and fewer once the space
      # predicate discards some (#49844).
      #
      # Set per connection under database.yml's `variables:`, where statement_timeout is set too,
      # rather than as a database default: ALTER DATABASE needs ownership, and neither a database
      # cloned from a template (the parallel test workers of dc:test:setup) nor a pg_dump/restore
      # without --create carries it over. Read with missing_ok, because the setting is registered
      # only once pgvector's library is loaded in the session; the connection's value is visible
      # before that.
      #
      # @return [Boolean]
      def iterative_scan_enabled?
        connection.select_value("SELECT current_setting('hnsw.iterative_scan', true)") == ITERATIVE_SCAN
      end

      private

      def drop_vector_index!(name, concurrently:)
        connection.execute("DROP INDEX #{'CONCURRENTLY ' if concurrently}IF EXISTS #{connection.quote_table_name(name)}")
      end

      def vector_index_prefix(external_system_id)
        "#{VECTOR_INDEX_PREFIX}#{uuid!(external_system_id).delete('-')}_"
      end

      def uuid!(value)
        value = value.to_s
        raise ArgumentError, "not a uuid: #{value.inspect}" unless value.uuid?

        value
      end
    end
  end
end
