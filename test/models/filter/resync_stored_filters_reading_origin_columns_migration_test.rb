# frozen_string_literal: true

require 'test_helper'
require DataCycleCore::Engine.root.join('db', 'data_migrate', '20261201083537_resync_stored_filters_reading_origin_columns')

module DataCycleCore
  # #33550: the SQL function of a named stored filter keeps the body the old code compiled, which
  # selects the origin columns DropExternalSourceColumnsFromThings dropped.
  class ResyncStoredFiltersReadingOriginColumnsMigrationTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @system = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'Resync-Origin') { |s| s.identifier = 'resync-origin' }
      @user = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
    end

    setup do
      @imported = create_content('Artikel', { name: "Resync #{SecureRandom.hex(4)}" })
      @imported.update!(external_source_id: @system.id, external_key: 'RESYNC-KEY')
    end

    test 'the function of an external system filter resolves again' do
      filter = stored_filter({ 't' => 'external_system', 'm' => 'i', 'v' => [@system.id], 'c' => 'a', 'n' => 'External_system', 'q' => 'import' })
      compiled_by_the_old_code(filter, %("things"."external_source_id" IN ('#{@system.id}')))

      assert_raises(ActiveRecord::StatementInvalid) { ActiveRecord::Base.transaction(requires_new: true) { resolve(filter) } }

      migrate

      assert_equal [@imported.id], resolve(filter)
    end

    # Filter::Common::Id gave the things table an alias of its own, so "things"."external_key" is not
    # what the body names.
    test 'the function of an external key filter resolves again' do
      filter = stored_filter({ 't' => 'id', 'v' => { 'text' => 'RESYNC-KEY' }, 'q' => 'external', 'n' => 'id' })
      compiled_by_the_old_code(filter, <<~SQL.squish)
        ("things"."id" IN ( SELECT "ess"."syncable_id" FROM "external_system_syncs" "ess" WHERE "ess"."external_key" = 'RESYNC-KEY'
        UNION ALL SELECT "thf459791bc8"."id" FROM "things" "thf459791bc8" WHERE "thf459791bc8"."external_key" = 'RESYNC-KEY' ))
      SQL

      migrate

      assert_equal [@imported.id], resolve(filter)
    end

    private

    def stored_filter(parameters)
      DataCycleCore::StoredFilter.create!(name: "Resync #{SecureRandom.hex(4)}", user: @user, language: ['de'], parameters: [parameters])
    end

    # The body develop's sync_sql_representation! writes for a filter in German, around +condition+.
    # Postgres validates a body against the schema when it creates the function, which this one passed
    # before the drop.
    def compiled_by_the_old_code(filter, condition)
      connection = ActiveRecord::Base.connection
      connection.execute('SET LOCAL check_function_bodies = off')
      connection.execute(<<~SQL.squish)
        CREATE OR REPLACE FUNCTION public.#{filter.sql_representation_name}() RETURNS SETOF uuid
        LANGUAGE sql STABLE SET search_path = public AS $body$
          SELECT "things"."id" FROM "things" WHERE "things"."content_type" != 'embedded' AND EXISTS (SELECT 1 FROM "thing_translations"
          WHERE "thing_translations"."thing_id" = "things"."id" AND "thing_translations"."locale" = 'de') AND #{condition}
        $body$
      SQL
      connection.execute('SET LOCAL check_function_bodies = on')
    end

    def resolve(filter)
      ActiveRecord::Base.connection.select_values(ActiveRecord::Base.sanitize_sql_array(['SELECT * FROM public.resolve_stored_search(?::uuid)', filter.id]))
    end

    def migrate
      ActiveRecord::Migration.suppress_messages { ResyncStoredFiltersReadingOriginColumns.new.up }
    end
  end
end
