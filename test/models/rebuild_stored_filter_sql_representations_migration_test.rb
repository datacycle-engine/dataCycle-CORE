# frozen_string_literal: true

require 'test_helper'
require DataCycleCore::Engine.root.join('db', 'data_migrate', '20261130082807_rebuild_stored_filter_sql_representations')

module DataCycleCore
  # [#53230] The migration rebuilds the SQL function of every named stored filter, and one it cannot
  # rebuild neither stops it nor loses its function.
  class RebuildStoredFilterSqlRepresentationsMigrationTest < DataCycleCore::TestCases::ActiveSupportTestCase
    # A filter naming no filter method fails in Ruby; one whose function Postgres refuses to replace fails
    # in SQL, which aborts the migration's transaction unless each rebuild runs in a savepoint of its own.
    test 'rebuilds every named filter and names the ones it cannot rebuild' do
      stale = create_filter([{ 'c' => 'a', 'm' => 'i', 'n' => 'content_ids', 't' => 'content_ids', 'v' => [SecureRandom.uuid] }])
      stale.drop_sql_representation!
      unknown_method = create_filter([{ 'c' => 'a', 'm' => 'i', 'n' => 'content_ids', 't' => 'content_ids', 'v' => [SecureRandom.uuid] }])
      unknown_method.update_columns(parameters: [{ 'c' => 'a', 'm' => 'i', 'n' => 'Unknown', 't' => 'instance_eval', 'v' => '1' }])
      other_return_type = create_filter([{ 'c' => 'a', 'm' => 'i', 'n' => 'content_ids', 't' => 'content_ids', 'v' => [SecureRandom.uuid] }])
      ActiveRecord::Base.connection.execute("DROP FUNCTION public.#{other_return_type.sql_representation_name}()")
      ActiveRecord::Base.connection.execute("CREATE FUNCTION public.#{other_return_type.sql_representation_name}() RETURNS SETOF text LANGUAGE sql AS $$ SELECT 'x' $$")
      migration = RebuildStoredFilterSqlRepresentations.new
      said = []

      migration.stub(:say, ->(message, *) { said << message }) { migration.up }

      assert sql_representation?(stale)
      assert sql_representation?(unknown_method)
      assert sql_representation?(other_return_type)
      assert(said.any? { |message| message.start_with?("#{unknown_method.id} #{unknown_method.name.inspect}: DataCycleCore::Error::Filter::UnknownFilterMethodError") })
      assert(said.any? { |message| message.start_with?("#{other_return_type.id} #{other_return_type.name.inspect}: ActiveRecord::StatementInvalid") })
    end

    private

    def create_filter(parameters)
      DataCycleCore::StoredFilter.create!(name: "Rebuild #{SecureRandom.hex(4)}", parameters:, language: ['de'], user_id: DataCycleCore::User.find_by(email: 'tester@datacycle.at').id)
    end

    def sql_representation?(stored_filter)
      ActiveRecord::Base.connection.select_value("SELECT to_regprocedure('public.#{stored_filter.sql_representation_name}()') IS NOT NULL")
    end
  end
end
