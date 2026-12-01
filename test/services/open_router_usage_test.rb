# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # The answers mirror OpenRouter's GET /api/v1/key (openrouter.ai/docs/api/reference/limits).
  class OpenRouterUsageTest < DataCycleCore::TestCases::ActiveSupportTestCase
    JSON_HEADERS = { 'Content-Type' => 'application/json' }.freeze

    # OpenRouterUsage.current keeps its answer in Rails.cache, which outlives a test
    setup { Rails.cache.clear }

    def service(key: 'sk-or-test', &)
      stubs = Faraday::Adapter::Test::Stubs.new(&)

      DataCycleCore::OpenRouterUsage.new(key, connection: Faraday.new do |faraday|
        faraday.response :raise_error
        faraday.response :json
        faraday.adapter :test, stubs
      end)
    end

    def key_answer(**data)
      [200, JSON_HEADERS, { data: { label: 'sk-or-v1-abc...xyz', usage: 80.5, usage_monthly: 12.4, **data } }.to_json]
    end

    test 'spending is what the limit has left subtracted from it, in the period it resets after' do
      open_router = service do |stub|
        stub.get('https://openrouter.ai/api/v1/key') do |env|
          assert_equal 'Bearer sk-or-test', env.request_headers['Authorization']
          key_answer(limit: 20, limit_remaining: 7.6, limit_reset: 'monthly')
        end
      end

      spent, limit, period = open_router.spending

      assert_in_delta 12.4, spent
      assert_equal [20.0, 'monthly'], [limit, period]
      assert_equal 62, DataCycleCore::OpenRouterUsage::Usage.new(spent, limit, period).percent
    end

    test "a key without a limit spends the UTC month's credits, of which no percent can be told" do
      unlimited = service { |stub| stub.get('https://openrouter.ai/api/v1/key') { key_answer(limit: nil, limit_remaining: nil, limit_reset: nil) } }
      zero = service { |stub| stub.get('https://openrouter.ai/api/v1/key') { key_answer(limit: 0, limit_remaining: 0, limit_reset: nil) } }
      untold = service { |stub| stub.get('https://openrouter.ai/api/v1/key') { [200, JSON_HEADERS, { data: { label: 'sk-or-v1-abc...xyz', limit: nil } }.to_json] } }

      assert_equal [12.4, nil, 'monthly'], unlimited.spending
      assert_equal [12.4, nil, 'monthly'], zero.spending
      assert_nil untold.spending
      assert_nil DataCycleCore::OpenRouterUsage::Usage.new(12.4, nil, 'monthly').percent
    end

    test 'an instance without a key asks nobody' do
      DataCycleCore::OpenRouterUsage.stub(:new, ->(*) { raise 'no request without a key' }) do
        assert_nil DataCycleCore::OpenRouterUsage.current(key: nil)
        assert_nil DataCycleCore::OpenRouterUsage.current(key: '')
      end
    end

    test 'every user sees the answer of one request, and nothing while OpenRouter refuses or does not answer' do
      requests = 0
      open_router = service do |stub|
        stub.get('https://openrouter.ai/api/v1/key') do
          requests += 1
          key_answer(limit: 20, limit_remaining: 7.6, limit_reset: 'monthly')
        end
      end

      DataCycleCore::OpenRouterUsage.stub(:new, open_router) do
        2.times { assert_equal 62, DataCycleCore::OpenRouterUsage.current(key: 'sk-or-test').percent }
      end

      assert_equal 1, requests

      [[:refused, ->(stub) { stub.get('https://openrouter.ai/api/v1/key') { [401, JSON_HEADERS, { error: { code: 401 } }.to_json] } }],
       [:unreachable, ->(stub) { stub.get('https://openrouter.ai/api/v1/key') { raise Faraday::ConnectionFailed, 'execution expired' } }]].each do |case_name, answer|
        Rails.cache.clear

        DataCycleCore::OpenRouterUsage.stub(:new, service(&answer)) do
          assert_nil DataCycleCore::OpenRouterUsage.current(key: 'sk-or-test'), case_name
        end
      end
    end

    test 'OpenRouter is asked again a minute after a request that failed, not before' do
      requests = 0
      open_router = service do |stub|
        stub.get('https://openrouter.ai/api/v1/key') do
          requests += 1
          raise Faraday::ConnectionFailed, 'execution expired' if requests == 1

          key_answer(limit: 20, limit_remaining: 7.6, limit_reset: 'monthly')
        end
      end

      percents = DataCycleCore::OpenRouterUsage.stub(:new, open_router) do
        [0, 59, 2].map do |seconds|
          travel seconds.seconds
          DataCycleCore::OpenRouterUsage.current(key: 'sk-or-test')&.percent
        end
      end

      assert_equal [nil, nil, 62], percents
      assert_equal 2, requests
    end
  end
end
