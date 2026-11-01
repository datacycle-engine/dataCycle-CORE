# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # The answers mirror Open WebUI 0.12's (routers/auths.py token_exchange, routers/chats.py).
  class OpenWebuiServiceTest < DataCycleCore::TestCases::ActiveSupportTestCase
    JSON_HEADERS = { 'Content-Type' => 'application/json' }.freeze
    EXCHANGE_PATH = '/api/v1/auths/oauth/oidc/token/exchange'

    def service(&)
      stubs = Faraday::Adapter::Test::Stubs.new(&)

      DataCycleCore::OpenWebuiService.new(Faraday.new('http://openwebui:8080') do |faraday|
        faraday.request :json
        faraday.response :json
        faraday.adapter :test, stubs
      end)
    end

    def session
      DataCycleCore::OpenWebuiService::Session.new('owui-jwt', nil)
    end

    def answer(status, body)
      [status, JSON_HEADERS, body.to_json]
    end

    test "the exchange turns dataCycle's token into a session of the user's" do
      open_webui = service do |stub|
        stub.post(EXCHANGE_PATH) do |env|
          assert_equal({ 'token' => 'dc-token' }, JSON.parse(env.body))
          answer(200, { token: 'owui-jwt', token_type: 'Bearer', expires_at: 1_800_000_000, id: 'u1', role: 'user' })
        end
      end

      assert_equal DataCycleCore::OpenWebuiService::Session.new('owui-jwt', 1_800_000_000), open_webui.exchange_token('dc-token')
    end

    test 'a user Open WebUI does not know has no session, nor one it asks to finish signing in first' do
      unknown = service { |stub| stub.post(EXCHANGE_PATH) { answer(403, { detail: 'User not found. Please sign in via the web interface first.' }) } }
      pending = service { |stub| stub.post(EXCHANGE_PATH) { answer(200, { next_step: 'pending' }) } }

      assert_nil unknown.exchange_token('dc-token')
      assert_nil pending.exchange_token('dc-token')
    end

    test 'an exchange Open WebUI limits, rejects or does not answer is an error' do
      [->(stub) { stub.post(EXCHANGE_PATH) { answer(429, { detail: 'Too many requests' }) } },
       ->(stub) { stub.post(EXCHANGE_PATH) { answer(400, { detail: 'Unable to determine which client the token was issued to' }) } },
       ->(stub) { stub.post(EXCHANGE_PATH) { raise Faraday::ConnectionFailed, 'Failed to open TCP connection to openwebui:8080' } }].each do |answer|
        assert_raises(DataCycleCore::OpenWebuiService::Error) { service(&answer).exchange_token('dc-token') }
      end
    end

    test "chats are read as the session's user, pinned ones and those in folders among them" do
      open_webui = service do |stub|
        stub.get('/api/v1/chats/') do |env|
          assert_equal 'Bearer owui-jwt', env.request_headers['Authorization']
          assert_equal({ 'page' => '1', 'include_pinned' => 'true', 'include_folders' => 'true' }, env.params)
          answer(200, [{ id: 'c1', title: 'Herbst-Events', updated_at: 1_761_600_000, created_at: 1_761_500_000 }])
        end
        stub.get('/api/v1/chats/c1') { answer(200, { id: 'c1', chat: { history: { currentId: 'a1', messages: {} } } }) }
      end

      assert_equal ['c1'], open_webui.chats(session).pluck('id')
      assert_equal 'a1', open_webui.chat(session, 'c1').dig('chat', 'history', 'currentId')
    end

    test 'a session Open WebUI no longer takes is refused, which an outage is not' do
      refused = service { |stub| stub.get('/api/v1/chats/') { answer(401, { detail: 'Invalid token' }) } }
      down = service { |stub| stub.get('/api/v1/chats/c1') { raise Faraday::TimeoutError, 'execution expired' } }

      assert_raises(DataCycleCore::OpenWebuiService::SessionRefused) { refused.chats(session) }
      error = assert_raises(DataCycleCore::OpenWebuiService::Error) { down.chat(session, 'c1') }
      assert_not_kind_of DataCycleCore::OpenWebuiService::SessionRefused, error
    end
  end
end
