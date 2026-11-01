# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Mcp
    # Unit tests for the query log. The integration tests (mcp_global_tools_test) cover the
    # route through both mounts; what stands here are the properties that cannot be produced there:
    # that a failed log write does NOT turn the tool call into an error response, and the edge cases
    # without a user or without a hit count.
    class QueryLogTest < DataCycleCore::TestCases::ActiveSupportTestCase
      before(:all) do
        @user = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
      end

      setup do
        @user.activities.where(activity_type: DataCycleCore::Mcp::QueryLog::ACTIVITY_TYPE).delete_all
      end

      test 'record keeps tool, arguments and count' do
        record(tool: DataCycleCore::Mcp::Tools::SearchContents, arguments: { query: 'Alpha' }, result: { count: 3, items: [] })

        assert_equal({ 'tool' => 'search_contents', 'arguments' => { 'query' => 'Alpha' }, 'count' => 3 }, logged.data.slice('tool', 'arguments', 'count'))
      end

      test 'record stores the error of a failed call' do
        record(tool: DataCycleCore::Mcp::Tools::GetContent, arguments: { id: 'x' }, error: ActiveRecord::RecordNotFound.new('nope'))

        assert_equal 'nope', logged.data['error']
      end

      # A tool without a hit count (get_content, elevation_profile) is logged all the same -- just
      # without a number, rather than with an invented 0.
      test 'a result without a count is logged without one instead of as zero' do
        record(tool: DataCycleCore::Mcp::Tools::GetContent, arguments: { id: 'x' }, result: { id: 'x', title: 'y' })

        assert_equal 'get_content', logged.data['tool']
        assert_not logged.data.key?('count')
      end

      test 'a string result is logged without a count' do
        record(tool: DataCycleCore::Mcp::Tools::GetContent, arguments: {}, result: 'plain text')

        assert_not logged.data.key?('count')
      end

      # The instrumentation runs in Tools::Publication#to_mcp_tool INSIDE the rescue that builds the error
      # response. Without the rescue in QueryLog.record, a write failure in the log would replace
      # the tool's correct result with an error response -- the call then fails although there was
      # nothing wrong with the query.
      test 'a failing log write never turns a successful tool call into an error' do
        broken = Class.new {
          def log_request_activity(**)
            raise 'activities table is gone'
          end

          def nil? = false
        }.new

        assert_nothing_raised do
          DataCycleCore::Mcp::QueryLog.record(
            context: { current_user: broken },
            tool: DataCycleCore::Mcp::Tools::SearchContents,
            arguments: {},
            result: { count: 1 }
          )
        end
      end

      test 'nothing is logged without a user' do
        assert_nil DataCycleCore::Mcp::QueryLog.record(context: {}, tool: DataCycleCore::Mcp::Tools::SearchContents, arguments: {})
      end

      # On the endpoint mount the entry hangs off the endpoint (as in the REST logging through
      # activitiable): the same number means something different instance-wide than inside an
      # endpoint.
      test 'an entry hangs off the endpoint it was measured against' do
        endpoint = DataCycleCore::StoredFilter.create!(name: 'mcp query log test', user_id: @user.id, api: true)

        record(tool: DataCycleCore::Mcp::Tools::SearchContents, arguments: {}, stored_filter: endpoint)

        assert_equal endpoint.id, logged.activitiable_id
      end

      test 'an instance-wide entry hangs off no endpoint' do
        record(tool: DataCycleCore::Mcp::Tools::SearchContents, arguments: {})

        assert_nil logged.activitiable_id
      end

      private

      def record(tool:, arguments:, result: nil, error: nil, stored_filter: nil)
        DataCycleCore::Mcp::QueryLog.record(
          context: { current_user: @user, stored_filter: },
          tool:,
          arguments:,
          result:,
          error:
        )
      end

      def logged
        @user.activities.where(activity_type: DataCycleCore::Mcp::QueryLog::ACTIVITY_TYPE).order(created_at: :desc).first
      end
    end
  end
end
