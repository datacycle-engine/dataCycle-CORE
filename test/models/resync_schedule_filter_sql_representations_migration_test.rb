# frozen_string_literal: true

require 'test_helper'
require DataCycleCore::Engine.root.join('db', 'data_migrate', '20261110141625_resync_schedule_filter_sql_representations')

module DataCycleCore
  # [#48325] A stored filter's SQL representation keeps the schedule SQL of its last save, so the
  # migration rebuilds every named filter that reaches a schedule filter, directly or through union_filter_ids.
  class ResyncScheduleFilterSqlRepresentationsMigrationTest < DataCycleCore::TestCases::ActiveSupportTestCase
    test 'rebuilds schedule filters and the named filters reaching them through union_filter_ids' do
      schedule_filter = create_filter('Schedule Filter', [{ 'c' => 'a', 'm' => 'i', 'n' => 'event_schedule', 't' => 'in_schedule', 'q' => 'absolute', 'v' => { 'from' => Date.current.iso8601 } }])
      unnamed_union = create_filter(nil, [union_filter(schedule_filter)])
      named_union = create_filter('Union Filter', [union_filter(unnamed_union)])
      unrelated = create_filter('Unrelated Filter', [{ 'c' => 'd', 'm' => 'i', 'n' => 'content_ids', 't' => 'content_ids', 'v' => [SecureRandom.uuid] }])
      [schedule_filter, named_union, unrelated].each(&:drop_sql_representation!)

      ResyncScheduleFilterSqlRepresentations.new.up

      assert sql_representation?(schedule_filter)
      assert sql_representation?(named_union)
      assert_not sql_representation?(unrelated)
    end

    private

    def create_filter(name, parameters)
      DataCycleCore::StoredFilter.create!(name:, parameters:, language: ['de'], user_id: DataCycleCore::User.find_by(email: 'tester@datacycle.at').id)
    end

    def union_filter(stored_filter)
      { 'c' => 'a', 'm' => 'i', 'n' => 'union_filter_ids', 't' => 'union_filter_ids', 'v' => [stored_filter.id] }
    end

    def sql_representation?(stored_filter)
      ActiveRecord::Base.connection.select_value("SELECT to_regprocedure('public.#{stored_filter.sql_representation_name}()') IS NOT NULL")
    end
  end
end
