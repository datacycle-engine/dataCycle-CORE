# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # The deleted endpoints page and count Thing::History.deleted_contents with a dct:deleted filter, newest
  # first (Api::V4::ContentsController#deleted). Both have to reach the partial index on deleted_at, with
  # the filter as its Index Cond: the planner needs the scope to imply the index's predicate, and the
  # filter to compare the column itself.
  class ThingHistoryDeletedContentsTest < DataCycleCore::TestCases::ActiveSupportTestCase
    INDEX = 'index_thing_histories_on_deleted_at'

    test 'a page of deleted contents is narrowed by the index on deleted_at' do
      plan = explain(deleted_since_november.order(deleted_at: :desc).limit(25).to_sql)

      assert_includes plan, INDEX
      assert_match(/Index Cond: \(deleted_at >= /, plan)
    end

    test 'their count is narrowed by the index on deleted_at' do
      plan = explain(deleted_since_november.select('COUNT(*)').to_sql)

      assert_includes plan, INDEX
      assert_match(/Index Cond: \(deleted_at >= /, plan)
    end

    private

    def deleted_since_november
      service = Class.new { include DataCycleCore::ApiService }.new
      Thing::History.deleted_contents.where(service.apply_timestamp_query_string({ 'min' => '2026-11-01' }, 'thing_histories.deleted_at'))
    end

    # Seq Scan off, which the few rows of the test database would otherwise always win. SET LOCAL
    # inside a savepoint ends with it, so the setting does not reach the next test of the class.
    def explain(sql)
      plan = nil

      ActiveRecord::Base.transaction(requires_new: true) do
        ActiveRecord::Base.connection.execute('SET LOCAL enable_seqscan = off')
        plan = ActiveRecord::Base.connection.select_values("EXPLAIN #{sql}").join("\n")
        raise ActiveRecord::Rollback
      end

      plan
    end
  end
end
