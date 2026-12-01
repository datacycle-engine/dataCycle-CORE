# frozen_string_literal: true

# [#53786] The duplicate filters read thing_duplicates now, but a named stored filter's
# stored_filter_<uuid>() function keeps the SQL of its last rebuild, so Grafana's resolve_stored_search()
# would keep planning the old exclusion over the duplicate_candidates view (87 functions on the Bayern
# copy). Picked by their body, which also holds the SQL that union_filter_ids copies in from nested
# filters. Where 20261130082807 already rebuilt every function with this code, none is left to pick.
#
# A filter whose function fails to rebuild keeps it and is named, so one broken filter cannot stop
# the deploy.
class RebuildDuplicateFilterSqlRepresentations < ActiveRecord::Migration[8.1]
  def up
    function_names = select_values(<<~SQL.squish)
      SELECT proname
      FROM pg_proc
      WHERE pronamespace = 'public'::regnamespace
        AND proname LIKE 'stored\\_filter\\_%'
        AND prosrc LIKE '%duplicate\\_candidates%'
    SQL
    scope = DataCycleCore::StoredFilter.where(id: function_names.map { |name| name.delete_prefix('stored_filter_').tr('_', '-') })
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
