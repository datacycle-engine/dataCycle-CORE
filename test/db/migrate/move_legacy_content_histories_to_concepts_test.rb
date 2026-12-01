# frozen_string_literal: true

require 'test_helper'
require DataCycleCore::Engine.root.join('db', 'migrate', '20261124075746_move_legacy_content_histories_to_concepts')

module DataCycleCore
  # The test schema is past the move, so each test recreates the legacy table and its mapping. Only a
  # chunk is in reach: the VACUUM between chunks cannot run inside the test's transaction, and the
  # rest of `up` runs on every fresh test database, with nothing to move.
  class MoveLegacyContentHistoriesToConceptsTest < DataCycleCore::TestCases::ActiveSupportTestCase
    def setup
      @concepts = DataCycleCore::Concept.order(:id).limit(2).pluck(:id)
      @history_id = SecureRandom.uuid
      create_legacy_tables
    end

    def teardown
      ActiveRecord::Base.connection.execute('DROP TABLE IF EXISTS legacy_classification_content_histories, legacy_classification_concepts')
    end

    test 'a chunk moves its rows onto the mapped concept and drops the ones mapped to none' do
      plain = map_classification(@concepts[0], concepts: 1)
      fanned_out = map_classification(@concepts[1], concepts: 2)
      kept = [insert_legacy_rows(plain).first, insert_legacy_rows(fanned_out).first]
      insert_legacy_rows(SecureRandom.uuid)

      counts = move_chunk(0)

      assert_equal({ 'taken' => 3, 'moved' => 2, 'collapsed' => 1 }, counts)
      assert_equal 0, legacy_rows_from(0)
      assert_equal [[kept[0], @concepts[0]], [kept[1], @concepts[1]]].sort, moved_rows.sort
    end

    test 'a chunk leaves the rows on the pages before its first' do
      insert_legacy_rows(map_classification(@concepts[0], concepts: 1), count: 300)
      on_first_page = legacy_rows_from(0) - legacy_rows_from(1)

      assert_predicate legacy_rows_from(1), :positive?, 'setup must fill more than one page'

      move_chunk(1)

      assert_equal on_first_page, legacy_rows_from(0)
      assert_equal 300 - on_first_page, moved_rows.size
    end

    test 'a stopped move names a transaction that has written but holds no snapshot' do
      writer = connect_writer
      writer.exec('BEGIN')
      writer.exec('SELECT pg_current_xact_id()')

      error = assert_raises(RuntimeError) do
        ActiveRecord::Migration.suppress_messages do
          MoveLegacyContentHistoriesToConcepts.new.send(:raise_snapshot_held!, 0)
        end
      end

      assert_includes error.message, "#{writer.backend_pid} client backend idle writer"
    ensure
      writer&.close
    end

    private

    def move_chunk(first_page)
      ActiveRecord::Migration.suppress_messages do
        MoveLegacyContentHistoriesToConcepts.new.send(:move_chunk, first_page)
      end
    end

    # A session of its own: the pool hands every checkout the test's pinned connection.
    def connect_writer
      raw = ActiveRecord::Base.connection.raw_connection
      PG.connect(host: raw.host, port: raw.port, user: raw.user, password: raw.pass, dbname: raw.db, application_name: 'idle writer')
    end

    def create_legacy_tables
      ActiveRecord::Base.connection.execute(<<~SQL.squish)
        CREATE TABLE legacy_classification_content_histories (
          id uuid DEFAULT gen_random_uuid() NOT NULL, content_data_history_id uuid, classification_id uuid,
          seen_at timestamp, created_at timestamp DEFAULT transaction_timestamp() NOT NULL,
          updated_at timestamp DEFAULT transaction_timestamp() NOT NULL, relation varchar
        );
        CREATE TABLE legacy_classification_concepts (
          classification_id uuid PRIMARY KEY, concept_id uuid, concepts bigint
        );
      SQL
    end

    def map_classification(concept_id, concepts:)
      classification_id = SecureRandom.uuid
      sql = 'INSERT INTO legacy_classification_concepts (classification_id, concept_id, concepts) VALUES (?, ?, ?)'
      ActiveRecord::Base.connection.execute(
        ActiveRecord::Base.sanitize_sql([sql, classification_id, concept_id, concepts])
      )
      classification_id
    end

    def insert_legacy_rows(classification_id, count: 1)
      ActiveRecord::Base.connection.exec_query(
        ActiveRecord::Base.sanitize_sql([<<~SQL.squish, @history_id, classification_id, count])
          INSERT INTO legacy_classification_content_histories (content_data_history_id, classification_id, relation)
          SELECT ?, ?, 'tags' FROM generate_series(1, ?)
          RETURNING id
        SQL
      ).rows.flatten
    end

    def legacy_rows_from(page)
      ActiveRecord::Base.connection.select_value(
        "SELECT COUNT(*) FROM legacy_classification_content_histories WHERE ctid >= '(#{page},0)'::tid"
      )
    end

    def moved_rows
      ActiveRecord::Base.connection.select_rows(
        ActiveRecord::Base.sanitize_sql(
          ['SELECT id, concept_id FROM concept_content_histories WHERE content_data_history_id = ?', @history_id]
        )
      )
    end
  end
end
