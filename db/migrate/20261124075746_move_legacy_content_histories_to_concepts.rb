# frozen_string_literal: true

# Finishes the content history half of 20260907120000_replace_classifications_with_concepts, which
# leaves the rows in `legacy_classification_content_histories`, with `legacy_classification_concepts`
# naming the concept each classification's rows move to. Copying the table needs room for it twice,
# so the rows move from its end instead, a chunk per transaction, and the VACUUM after each chunk
# cuts the emptied pages off the file: the disk never holds more than the table and one chunk.
#
# Every step is safe to rerun, so a deploy that dies half-way resumes where it stopped - a row is in
# one table or the other. A database the earlier cut copied the table on has nothing left to move and
# finds its indexes in place.
class MoveLegacyContentHistoriesToConcepts < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  # 1 GiB of 8 KiB heap pages: what one chunk adds to the disk before its VACUUM takes it back.
  CHUNK_PAGES = 131_072

  # How long a transaction older than a chunk may keep its rows on disk before the move gives up.
  SNAPSHOT_WAIT = 10.minutes

  def up
    move_legacy_rows if table_exists?(:legacy_classification_content_histories)
    index_concept_content_histories
    analyze_concept_content_histories
  end

  # The rollback is the dump taken by the deploy this migration is part of.
  def down
    raise ActiveRecord::IrreversibleMigration
  end

  private

  # The legacy indexes go first: a move by ctid has no use for them, and every VACUUM below would
  # otherwise scan all of them for the dead rows its chunk left. Autovacuum stays off the target
  # while it fills: on burgenland's copy, an autovacuum worker on it held a snapshot across a chunk
  # for 100 seconds.
  #
  # The last chunk runs under a lock and drops the table with it. Nothing writes to the table since
  # the cut renamed it, but a chunk takes every row from its first page on, so even a row landing at
  # the end would go with the next chunk, and none can land after the last.
  def move_legacy_rows
    execute <<~SQL.squish
      ALTER TABLE legacy_classification_content_histories DROP CONSTRAINT IF EXISTS classification_content_histories_pkey;
      DROP INDEX IF EXISTS classification_content_data_history_id_idx;
      DROP INDEX IF EXISTS index_classification_content_histories_on_classification_id;
      ALTER TABLE concept_content_histories SET (autovacuum_enabled = false);
    SQL

    counts = Hash.new(0)
    first_page = legacy_page_count - CHUNK_PAGES

    while first_page.positive?
      counts.merge!(move_chunk(first_page)) { |_, total, chunk| total + chunk }
      truncate_moved_pages(first_page)
      first_page -= CHUNK_PAGES
    end

    transaction do
      execute 'LOCK TABLE legacy_classification_content_histories IN ACCESS EXCLUSIVE MODE'
      counts.merge!(move_chunk(0)) { |_, total, chunk| total + chunk }
      drop_table :legacy_classification_content_histories
      drop_table :legacy_classification_concepts
    end

    say "this run #{moved_summary(counts)}"
  end

  # One statement, so a chunk moves whole or not at all. A row whose classification projects to no
  # concept leaves the legacy table all the same: that is the drop the cut documents. Each chunk says
  # its counts, so a run that stops later has already logged its share. exec_query rather than
  # select_one, which the query cache could answer without running the DELETE at all.
  def move_chunk(first_page)
    exec_query(<<~SQL.squish).first.tap { |chunk| say moved_summary(chunk), true }
      WITH taken AS (
        DELETE FROM legacy_classification_content_histories
        WHERE ctid >= '(#{first_page},0)'::tid
        RETURNING id, content_data_history_id, classification_id, seen_at, created_at, updated_at, relation
      ), moved AS (
        INSERT INTO concept_content_histories (id, content_data_history_id, concept_id, seen_at, created_at, updated_at, relation)
        SELECT taken.id, taken.content_data_history_id, lcc.concept_id, taken.seen_at, taken.created_at, taken.updated_at, taken.relation
        FROM taken
        JOIN legacy_classification_concepts lcc ON lcc.classification_id = taken.classification_id
        RETURNING 1
      )
      SELECT
        (SELECT COUNT(*) FROM taken) AS taken,
        (SELECT COUNT(*) FROM moved) AS moved,
        (SELECT COUNT(*) FROM taken
          JOIN legacy_classification_concepts lcc ON lcc.classification_id = taken.classification_id
          WHERE lcc.concepts > 1) AS collapsed
    SQL
  end

  def moved_summary(counts)
    "moved #{counts['moved']} content history assignments, dropped #{counts['taken'] - counts['moved']} whose classification projects to no concept, kept the lowest concept for #{counts['collapsed']} projecting to several"
  end

  # VACUUM only takes back rows no open transaction can still see. One older than the chunk keeps
  # them on disk, and every further chunk would add its size on top, so the move waits for it - a
  # job's query ends within seconds - and stops at SNAPSHOT_WAIT, which a pg_dump or a forgotten
  # psql session outlasts.
  def truncate_moved_pages(first_page)
    deadline = SNAPSHOT_WAIT.from_now

    loop do
      execute 'VACUUM (TRUNCATE) legacy_classification_content_histories'
      return if legacy_page_count <= first_page

      raise_snapshot_held!(first_page) if Time.current > deadline
      sleep 10
    end
  end

  # A transaction that has written holds VACUUM back by its xid even between statements, where it has
  # no snapshot and so no backend_xmin: a psql session left open after an UPDATE.
  def raise_snapshot_held!(first_page)
    holders = select_rows(<<~SQL.squish).map { |row| row.join(' ') }
      SELECT pid, backend_type, application_name, xact_start FROM pg_stat_activity
      WHERE datname = current_database() AND (backend_xmin IS NOT NULL OR backend_xid IS NOT NULL)
        AND pid <> pg_backend_pid()
      ORDER BY xact_start
    SQL

    raise "VACUUM left legacy_classification_content_histories at #{legacy_page_count} pages instead of #{first_page} " \
          "for #{SNAPSHOT_WAIT.inspect}: an open transaction still sees the rows moved off them (#{holders.join('; ')}). " \
          'Rerun once it has ended, the rows moved so far stay moved.'
  end

  def legacy_page_count
    select_value("SELECT pg_relation_size('legacy_classification_content_histories') / current_setting('block_size')::int")
  end

  # Built once the rows are in: a sorted build packs the B-trees tighter than maintaining them row by
  # row through the move would, in a fraction of the time. One statement each, so a rerun keeps the
  # indexes an earlier run finished. The disk peaks here rather than in the move: on burgenland's
  # 480 million rows each build's sort files took 12.5 GiB on top of the indexes.
  def index_concept_content_histories
    execute 'CREATE UNIQUE INDEX IF NOT EXISTS concept_content_histories_pkey ON concept_content_histories USING btree (id)'
    execute 'CREATE INDEX IF NOT EXISTS concept_content_data_history_id_idx ON concept_content_histories USING btree (content_data_history_id)'
    execute 'CREATE INDEX IF NOT EXISTS index_concept_content_histories_on_concept_id ON concept_content_histories USING btree (concept_id)'
    return if primary_key(:concept_content_histories)

    execute 'ALTER TABLE concept_content_histories ADD CONSTRAINT concept_content_histories_pkey PRIMARY KEY USING INDEX concept_content_histories_pkey'
  end

  # Hands the table back to autovacuum, with the statistics it went without while move_legacy_rows
  # kept autovacuum off it: the planner meets the full table at the restart that follows.
  def analyze_concept_content_histories
    execute 'ALTER TABLE concept_content_histories RESET (autovacuum_enabled)'
    execute 'ANALYZE concept_content_histories'
  end
end
