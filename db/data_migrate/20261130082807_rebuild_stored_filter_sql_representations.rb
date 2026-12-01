# frozen_string_literal: true

# [#53230] Rebuilds the SQL function of every named stored filter once. Concept merges and destroys
# rewrote the parameters of stored filters without rebuilding their functions, and
# 20261104075611_merge_keyless_concept_scheme_duplicates rebuilt the filters it repointed but not the
# named filters nesting them. Any instance may hold such stale functions since the last full rebuild
# (20260908090000), so all of them are rebuilt rather than checked one by one.
#
# A filter whose function fails to rebuild keeps it and is named, so one broken filter cannot stop
# the deploy.
class RebuildStoredFilterSqlRepresentations < ActiveRecord::Migration[8.1]
  def up
    scope = DataCycleCore::StoredFilter.named
    failed = []

    say_with_time "rebuilding #{scope.count} SQL representation(s)" do
      scope.find_each do |stored_filter|
        DataCycleCore::StoredFilter.transaction(requires_new: true) { stored_filter.sync_sql_representation! }
      rescue StandardError => e
        failed << "#{stored_filter.id} #{stored_filter.name.inspect}: #{e.class} #{e.message.truncate(200)}"
      end
    end

    failed.each { |line| say(line, true) }
  end

  def down
    # The representation always mirrors the current filter code, so there is nothing to restore.
  end
end
