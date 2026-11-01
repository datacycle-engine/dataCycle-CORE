# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class RackAttackAuthThrottleTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    before(:all) do
      @routes = Engine.routes
    end

    test 'rack-attack blocks excessive requests by user to API auth endpoint' do
      user = DataCycleCore::User.first
      ip = '1.2.3.4'

      # freeze time, so all requests fall into the same throttle window
      freeze_time do
        6.times do |i|
          post api_v4_authentication_login_path, params: { email: user.email, password: "wrong_extra#{i}" }, headers: { 'REMOTE_ADDR' => ip }
          break if response.status.to_s == '429'
        end

        assert_response :too_many_requests
        assert_equal '429', response.status.to_s
        assert_predicate response.headers['Retry-After'], :present?
      end
    end

    test 'rack-attack blocks excessive requests by user to API auth endpoint with a JSON body' do
      assert_throttled_by_email { |ip| post api_v4_authentication_login_path, params: { email: 'sprayed@example.com', password: 'wrong' }, as: :json, headers: { 'REMOTE_ADDR' => ip } }
    end

    test 'rack-attack blocks excessive requests by user to API auth endpoint despite a user[email] param' do
      assert_throttled_by_email { |ip| post api_v4_authentication_login_path, params: { email: 'sprayed@example.com', password: 'wrong', user: { email: "decoy_#{ip}@example.com" } }, headers: { 'REMOTE_ADDR' => ip } }
    end

    test 'rack-attack blocks excessive requests by user to web auth endpoint with a JSON body' do
      assert_throttled_by_email { |ip| post '/users/sign_in', params: { user: { email: 'sprayed@example.com', password: 'wrong' } }, as: :json, headers: { 'REMOTE_ADDR' => ip } }
    end

    test 'rack-attack blocks excessive requests by user to API auth endpoint over basic auth' do
      assert_throttled_by_email { |ip| post api_v4_authentication_login_path, headers: { Authorization: ActionController::HttpAuthentication::Basic.encode_credentials('sprayed@example.com', 'wrong'), 'REMOTE_ADDR' => ip } }
    end

    test 'rack-attack blocks excessive requests by user to web auth endpoint' do
      user = DataCycleCore::User.first
      ip = '5.6.7.8'

      # freeze time, so all requests fall into the same throttle window
      freeze_time do
        6.times do |i|
          post '/users/sign_in', params: { user: { email: user.email, password: "wrong_extra#{i}" } }, headers: { 'REMOTE_ADDR' => ip }
          break if response.status.to_s == '429'
        end

        assert_response :too_many_requests
        assert_equal '429', response.status.to_s
        assert_predicate response.headers['Retry-After'], :present?
        assert_equal 'text/plain', response.media_type
      end
    end

    test 'rack-attack answers the API auth endpoint in the api error format' do
      user = DataCycleCore::User.first
      ip = '4.3.2.1'

      # freeze time, so all requests fall into the same throttle window
      freeze_time do
        11.times do |i|
          post api_v4_authentication_login_path, params: { email: user.email, password: "wrong_extra#{i}" }, headers: { 'REMOTE_ADDR' => ip }
          break if response.status.to_s == '429'
        end

        assert_response :too_many_requests
        assert_equal 'application/json', response.media_type
        assert_equal 'too_many_requests', response.parsed_body.dig('errors', 0, 'detail')
        assert_predicate response.headers['Retry-After'], :present?
      end
    end

    test 'rack-attack blocks excessive requests by IP across multiple users to API auth endpoint' do
      users = DataCycleCore::User.limit(2).to_a
      raise 'need at least 2 users for this test' unless users.size == 2

      ip = '8.8.8.8'

      # freeze time, so all requests fall into the same throttle window
      freeze_time do
        11.times do |i|
          user = users[i % 2]
          post api_v4_authentication_login_path, params: { email: user.email, password: "wrong_extra#{i}" }, headers: { 'REMOTE_ADDR' => ip }
          break if response.status.to_s == '429'
        end

        assert_response :too_many_requests
        assert_equal '429', response.status.to_s
        assert_predicate response.headers['Retry-After'], :present?
      end
    end

    test 'rack-attack blocks excessive requests by IP across multiple users to web auth endpoint' do
      users = DataCycleCore::User.limit(2).to_a
      raise 'need at least 2 users for this test' unless users.size == 2

      ip = '9.9.9.9'

      # freeze time, so all requests fall into the same throttle window
      freeze_time do
        11.times do |i|
          user = users[i % 2]
          post '/users/sign_in', params: { user: { email: user.email, password: "wrong_extra#{i}" } }, headers: { 'REMOTE_ADDR' => ip }
          break if response.status.to_s == '429'
        end

        assert_response :too_many_requests
        assert_equal '429', response.status.to_s
        assert_predicate response.headers['Retry-After'], :present?
      end
    end

    ['/api/v4/auth/login.json', '/api/v4/any_subversion/auth/login'].each do |path|
      test "rack-attack blocks excessive requests by IP across multiple users to #{path}" do
        assert_throttled_by_ip { |email| post path, params: { email:, password: 'wrong' }, headers: { 'REMOTE_ADDR' => '10.0.0.1' } }
      end
    end

    ['/users/sign_in.json', '/users/sign_in.html'].each do |path|
      test "rack-attack blocks excessive requests by IP across multiple users to #{path}" do
        assert_throttled_by_ip { |email| post path, params: { user: { email:, password: 'wrong' } }, headers: { 'REMOTE_ADDR' => '10.0.0.2' } }
      end
    end

    test 'rack-attack blocks excessive requests by IP to /users/sign_in despite a rotating Forwarded header' do
      assert_throttled_by_ip do |email, attempt|
        post '/users/sign_in', params: { user: { email:, password: 'wrong' } }, headers: { 'X-Forwarded-For' => '203.0.113.5', 'Forwarded' => "for=198.51.100.#{attempt}" }

        assert_equal '203.0.113.5', request.remote_ip
      end
    end

    # the throttles watch the login paths only, so no other route may check a password
    test 'POST /api/v4/users checks no password named by a client-sent warden_strategy' do
      password = Devise.friendly_token
      user = build_throwaway_user(password:)

      post api_v4_users_path, params: { warden_strategy: 'email_password', email: user.email, password: }

      assert_response :unauthorized
    end

    test 'GET /api/v4/users checks no password sent as basic auth' do
      password = Devise.friendly_token
      user = build_throwaway_user(password:)

      get api_v4_users_path, headers: { Authorization: ActionController::HttpAuthentication::Basic.encode_credentials(user.email, password) }

      assert_response :unauthorized
    end

    private

    # every address is tried once, so only the limit per IP can answer 429
    def assert_throttled_by_ip
      sprayer = SecureRandom.hex(4)

      freeze_time do
        11.times do |i|
          yield "sprayed_#{sprayer}_#{i}@example.com", i
          break if response.status == 429
        end

        assert_response :too_many_requests
      end
    end

    # every IP tries the address once, so only the limit per address can answer 429
    def assert_throttled_by_email
      freeze_time do
        6.times do |i|
          yield "10.0.1.#{i}"
          break if response.status == 429
        end

        assert_response :too_many_requests
      end
    end
  end
end
