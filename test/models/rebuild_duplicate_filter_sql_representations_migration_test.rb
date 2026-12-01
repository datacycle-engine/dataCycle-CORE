# frozen_string_literal: true

require 'test_helper'
require DataCycleCore::Engine.root.join('db', 'data_migrate', '20261130122114_rebuild_duplicate_filter_sql_representations')

module DataCycleCore
  # [#53786] The migration rebuilds the SQL functions that still read the duplicate_candidates view and
  # leaves every other function as it is.
  class RebuildDuplicateFilterSqlRepresentationsMigrationTest < DataCycleCore::TestCases::ActiveSupportTestCase
    STALE_BODY = 'SELECT original_id FROM duplicate_candidates WHERE NOT false_positive'
    UNRELATED_BODY = 'SELECT id FROM things WHERE false'

    test 'rebuilds the functions reading the duplicate_candidates view and names the ones it cannot rebuild' do
      stale = create_filter([{ 'c' => 'a', 'm' => 'n', 'n' => 'duplicate_candidates', 't' => 'boolean', 'v' => 'false' }])
      replace_body(stale, STALE_BODY)
      unknown_method = create_filter([{ 'c' => 'a', 'm' => 'n', 'n' => 'duplicate_candidates', 't' => 'boolean', 'v' => 'false' }])
      unknown_method.update_columns(parameters: [{ 'c' => 'a', 'm' => 'i', 'n' => 'Unknown', 't' => 'instance_eval', 'v' => '1' }])
      replace_body(unknown_method, STALE_BODY)
      unrelated = create_filter([{ 'c' => 'a', 'm' => 'i', 'n' => 'content_ids', 't' => 'content_ids', 'v' => [SecureRandom.uuid] }])
      replace_body(unrelated, UNRELATED_BODY)
      migration = RebuildDuplicateFilterSqlRepresentations.new
      said = []

      migration.stub(:say, ->(message, *) { said << message }) { migration.up }

      assert_includes body(stale), 'thing_duplicates'
      assert_not_includes body(stale), 'duplicate_candidates'
      assert_equal STALE_BODY, body(unknown_method)
      assert(said.any? { |message| message.start_with?("#{unknown_method.id} #{unknown_method.name.inspect}: DataCycleCore::Error::Filter::UnknownFilterMethodError") })
      assert_equal UNRELATED_BODY, body(unrelated)
    end

    private

    def create_filter(parameters)
      DataCycleCore::StoredFilter.create!(name: "Duplicates #{SecureRandom.hex(4)}", parameters:, language: ['de'], user_id: DataCycleCore::User.find_by(email: 'tester@datacycle.at').id)
    end

    def replace_body(stored_filter, sql)
      ActiveRecord::Base.connection.execute(<<~SQL.squish)
        CREATE OR REPLACE FUNCTION public.#{stored_filter.sql_representation_name}() RETURNS SETOF uuid LANGUAGE sql STABLE AS $body$#{sql}$body$
      SQL
    end

    def body(stored_filter)
      ActiveRecord::Base.connection.select_value("SELECT prosrc FROM pg_proc WHERE proname = '#{stored_filter.sql_representation_name}'")
    end
  end
end
