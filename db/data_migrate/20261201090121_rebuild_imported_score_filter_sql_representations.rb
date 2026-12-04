# frozen_string_literal: true

# [#53749] Filter::Common::AdvancedNumeric compares content_score and feratel_content_score through the
# indexes of AddScoreIndexesToSearches now, but a named stored filter's stored_filter_<uuid>() function
# keeps the SQL of its last rebuild, so Grafana's resolve_stored_search() would keep testing every value
# of the array through jsonb_array_elements (66 of 1,124 functions on the Rheinland-Pfalz copy). The
# functions are picked by that jsonb_array_elements call in their body, which also holds the SQL
# union_filter_ids copies in from nested filters; where 20261130082807 already rebuilt every function
# with this code, none is left to pick.
#
# A filter whose function fails to rebuild keeps it and is named, so one broken filter cannot stop
# the deploy.
class RebuildImportedScoreFilterSqlRepresentations < ActiveRecord::Migration[8.1]
  STALE_COMPARISONS = [
    "jsonb_array_elements(searches.advanced_attributes -> 'content_score')",
    "jsonb_array_elements(searches.advanced_attributes -> 'feratel_content_score')"
  ].freeze

  def up
    function_names = select_values(<<~SQL.squish)
      SELECT proname
      FROM pg_proc
      WHERE pronamespace = 'public'::regnamespace
        AND proname LIKE 'stored\\_filter\\_%'
        AND (#{STALE_COMPARISONS.map { |comparison| "strpos(prosrc, #{connection.quote(comparison)}) > 0" }.join(' OR ')})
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
