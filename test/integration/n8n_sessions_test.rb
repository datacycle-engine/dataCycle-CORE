# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # nginx's auth_request (datacycle-docker's nginx/snippets/n8n-locations.conf) asks n8n_session_path
  # before every request to /n8n/ and sends a page load it refuses with 401 to new_n8n_session_path.
  class N8nSessionsTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    include DataCycleCore::N8nTestHelper
    include DataCycleCore::AiCockpitTestHelper

    setup do
      @tester = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
      grant_ai_cockpit(@tester)
    end

    def own_account
      DataCycleCore::N8nAccount.create!(user: @tester, n8n_user_id: 'tester-n8n-id', email: @tester.email, password: 'Stored1Secret')
    end

    def system_admin
      DataCycleCore::User.find_or_create_by!(email: 'n8n-system-admin@datacycle.at') do |user|
        user.given_name = 'System'
        user.password = 'Zx91KQp420aBvT7Lm'
        user.confirmed_at = 1.day.ago
        user.providers = { 'pixelpoint_aad_v2' => 'test-system-admin' }
        user.role = DataCycleCore::Role.find_by(name: 'system_admin')
      end
    end

    def sign_in_to_n8n_as_owner
      owner_credentials = ['owner@example.com', 'Owner1Secret']
      n8n = Minitest::Mock.new.expect(:sign_in, DataCycleCore::N8nService::Session.new(n8n_token('owner-n8n-id')), owner_credentials)

      DataCycleCore::Feature::AiCockpit.stub(:n8n_owner_credentials, owner_credentials) do
        DataCycleCore::N8nService.stub(:new, n8n) { get new_n8n_session_path }
      end
      n8n.verify
    end

    test 'a request without a dataCycle session is refused for the sign in' do
      get n8n_session_path

      assert_response :unauthorized
    end

    test 'a user without the n8n permission is refused' do
      sign_in(DataCycleCore::User.find_by(email: 'guest@datacycle.at'))

      get n8n_session_path

      assert_response :forbidden
    end

    test 'a user without an n8n session is refused for the sign in' do
      sign_in(@tester)

      get n8n_session_path

      assert_response :unauthorized
    end

    test 'the n8n session the previous user left in the browser is refused' do
      own_account
      sign_in(@tester)
      cookies[DataCycleCore::N8nService::COOKIE] = n8n_token('previous-n8n-id')

      get n8n_session_path

      assert_response :unauthorized
    end

    test 'the own n8n session passes, even for a page load that asks for html' do
      own_account
      sign_in(@tester)
      cookies[DataCycleCore::N8nService::COOKIE] = n8n_token('tester-n8n-id')

      get n8n_session_path, headers: { 'Accept' => 'text/html' }

      assert_response :no_content
    end

    test 'signing in hands the browser the n8n session cookie and returns to the page asked for' do
      sign_in(@tester)
      n8n_session = DataCycleCore::N8nService::Session.new(n8n_token('tester-n8n-id'))

      DataCycleCore::N8nAccount.stub(:sign_in, n8n_session) do
        get new_n8n_session_path, params: { return_to: '/n8n/workflow/abc123' }
      end

      assert_redirected_to '/n8n/workflow/abc123'
      assert_equal n8n_session.token, cookies[DataCycleCore::N8nService::COOKIE]
    end

    test 'signing in returns only below n8n and not to its sign in page' do
      sign_in(@tester)
      n8n_session = DataCycleCore::N8nService::Session.new(n8n_token('tester-n8n-id'))

      ['https://evil.example.com/n8n/', '/users', '/n8n/../users', '/n8n/signin', nil].each do |return_to|
        DataCycleCore::N8nAccount.stub(:sign_in, n8n_session) do
          get new_n8n_session_path, params: { return_to: }
        end

        assert_redirected_to '/n8n/', "return_to #{return_to.inspect}"
      end
    end

    test 'a failed sign in returns to dataCycle with a message' do
      sign_in(@tester)

      DataCycleCore::N8nAccount.stub(:sign_in, ->(_user) { raise DataCycleCore::N8nService::Error, 'n8n is unreachable' }) do
        get new_n8n_session_path
      end

      assert_redirected_to root_path
      assert_predicate flash[:alert], :present?
    end

    test 'signing in takes the n8n permission' do
      sign_in(DataCycleCore::User.find_by(email: 'guest@datacycle.at'))

      get new_n8n_session_path

      assert_response :redirect
      assert_not URI.parse(response.location).path.start_with?(DataCycleCore::Feature::AiCockpit.n8n_path)
      assert_nil cookies[DataCycleCore::N8nService::COOKIE].presence
    end

    test 'a system admin without the n8n permission is refused like everyone else' do
      sign_in(system_admin)

      get n8n_session_path

      assert_response :forbidden
    end

    test 'a system admin works in n8n as its owner' do
      grant_ai_cockpit(system_admin)
      sign_in(system_admin)

      sign_in_to_n8n_as_owner
      get n8n_session_path

      assert_response :no_content
    end

    test 'the owner session stops passing once the user no longer works in n8n as its owner' do
      user = system_admin
      # keeps the n8n permission after the demotion, so what refuses it is the owner session
      grant_ai_cockpit(user)
      sign_in(user)
      sign_in_to_n8n_as_owner
      get n8n_session_path

      assert_response :no_content

      user.update!(role: DataCycleCore::Role.find_by(name: 'admin'))
      get n8n_session_path

      assert_response :unauthorized
    end

    test 'the owner session passes only where dataCycle signed the system admin in as the owner' do
      grant_ai_cockpit(system_admin)
      sign_in(system_admin)
      cookies[DataCycleCore::N8nService::COOKIE] = n8n_token('owner-n8n-id')

      get n8n_session_path

      assert_response :unauthorized
    end
  end
end
