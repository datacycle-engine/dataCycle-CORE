# frozen_string_literal: true

# [#33550] A named stored filter is also a SQL function (StoredFilter#sync_sql_representation!), and its
# body keeps the SQL of the filter's last save. Postgres does not tie such a body to the columns it
# names, so a body the old code compiled still selects things.external_source_id or
# things.external_key after DropExternalSourceColumnsFromThings dropped them, and resolve_stored_search,
# which the Grafana dashboards call, raises PG::UndefinedColumn for that filter. A body reads a column
# only by its name, so every one of them names one of the two, whatever alias the table has: the
# external key filter's is "th<hex>". One that names external_system_syncs.external_key is rebuilt too.
class ResyncStoredFiltersReadingOriginColumns < ActiveRecord::Migration[8.1]
  def up
    say_with_time 'rebuilding the SQL representations that name the dropped origin columns' do
      ['external_source_id', 'external_key'].each do |column|
        DataCycleCore::StoredFilter.sync_sql_representations_containing(column)
      end
    end
  end

  def down
    # The representation always mirrors the current filter code, so there is nothing to restore.
  end
end
