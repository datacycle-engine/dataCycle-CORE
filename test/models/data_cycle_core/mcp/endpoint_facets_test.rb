# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Mcp
    class EndpointFacetsTest < DataCycleCore::TestCases::ActiveSupportTestCase
      # list_facets and resolve_concepts each derive the trees of the same result space, and on a
      # large instance every pass over it costs seconds.
      test 'the trees of a result space are counted once within the cache lifetime' do
        context = { base_query: DataCycleCore::Filter::Search.new(locale: ['de']) }

        DataCycleCore::Mcp::EndpointFacets.new(context).schemes

        assert_no_queries_match(/collected_concept_contents/) { DataCycleCore::Mcp::EndpointFacets.new(context).schemes }
      end

      test 'the structure of the trees is measured once within the cache lifetime' do
        context = { base_query: DataCycleCore::Filter::Search.new(locale: ['de']) }

        DataCycleCore::Mcp::EndpointFacets.new(context).metrics.for(nil)

        assert_no_queries_match(/concept_paths/) { DataCycleCore::Mcp::EndpointFacets.new(context).metrics.for(nil) }
      end

      test 'a stale structure of the trees is measured anew after the response' do
        context = { base_query: DataCycleCore::Filter::Search.new(locale: ['de']) }
        request = Struct.new(:env).new({ 'rack.response_finished' => [] })

        DataCycleCore::Mcp::EndpointFacets.new(context).metrics.for(nil)

        travel(DataCycleCore::Mcp::Measurement::FRESH_TTL + 1.minute) do
          DataCycleCore::Mcp::Measurement.refresh_after_response(request, ActionDispatch::Response.new) { DataCycleCore::Mcp::EndpointFacets.new(context).metrics.for(nil) }

          assert_queries_match(/concept_paths/) { request.env['rack.response_finished'].each { |callback| callback.call(request.env, 200, {}, nil) } }
        end
      end

      # SET LOCAL holds until the transaction ends, so the count has to run inside it: after it, the
      # statement would still be sent and change nothing.
      test 'the trees of a result space are counted without Memoize' do
        context = { base_query: DataCycleCore::Filter::Search.new(locale: ['de']) }
        statements = []

        ActiveSupport::Notifications.subscribed(->(*, payload) { statements << payload[:sql] }, 'sql.active_record') do
          DataCycleCore::Mcp::EndpointFacets.new(context).schemes
        end

        memoize_off = statements.index { |sql| sql.include?('SET LOCAL enable_memoize = off') }
        released = statements.index.with_index { |sql, index| index > memoize_off && sql.start_with?('RELEASE SAVEPOINT') }

        assert_match(/collected_concept_contents/, statements[memoize_off...released].join("\n"))
      end
    end
  end
end
