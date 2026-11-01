# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class N8nAccountTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include DataCycleCore::N8nTestHelper

    OWNER_CREDENTIALS = ['owner@example.com', 'Owner1Secret'].freeze

    # records what dataCycle asks of n8n and answers the way DataCycleCore::N8nService would
    class FakeN8n
      include DataCycleCore::N8nTestHelper

      attr_reader :calls

      # @param refused_keys [Array<String>] the MCP keys n8n answers with 401
      def initialize(refused_keys: [])
        @calls = []
        @refused_keys = refused_keys
      end

      def sign_in(email, password)
        @calls << [:sign_in, email, password]
        session(email == OWNER_CREDENTIALS.first ? 'owner-n8n-id' : 'n8n-user-id')
      end

      def invite(owner, email)
        @calls << [:invite, owner.n8n_user_id, email]
        'invitation-token'
      end

      def accept_invitation(token, first_name:, last_name:, password:)
        @calls << [:accept_invitation, token, first_name, last_name, password]
        session('n8n-user-id')
      end

      def rotate_mcp_api_key(session)
        @calls << [:rotate_mcp_api_key, session.n8n_user_id]
        "mcp-key-#{@calls.count { |call| call.first == :rotate_mcp_api_key }}"
      end

      def call_mcp(api_key, method, body, headers)
        @calls << [:call_mcp, api_key, method, body, headers]
        Faraday::Response.new(status: @refused_keys.include?(api_key) ? 401 : 200, body: 'answer')
      end

      private

      def session(id)
        DataCycleCore::N8nService::Session.new(n8n_token(id))
      end
    end

    setup do
      @user = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
      @n8n = FakeN8n.new
    end

    test 'the first sign in invites the user as the owner and accepts with a password only dataCycle knows' do
      DataCycleCore::Feature::AiCockpit.stub(:n8n_owner_credentials, OWNER_CREDENTIALS) do
        DataCycleCore::N8nAccount.sign_in(@user, service: @n8n)
      end

      password = @n8n.calls.last.last
      account = DataCycleCore::N8nAccount.find_by!(user: @user)

      assert_equal [
        [:sign_in, *OWNER_CREDENTIALS],
        [:invite, 'owner-n8n-id', @user.email],
        [:accept_invitation, 'invitation-token', @user.given_name.presence || @user.email, @user.family_name.presence || '-', password]
      ], @n8n.calls
      assert_equal ['n8n-user-id', @user.email, password], [account.n8n_user_id, account.email, account.password]
      assert_not_includes account.password_ciphertext, password
      assert_match(/\A(?=.*\d)(?=.*[A-Z]).{8,64}\z/, password)
    end

    test 'a later sign in uses the stored account, even after an email change in dataCycle' do
      DataCycleCore::N8nAccount.create!(user: @user, n8n_user_id: 'n8n-user-id', email: 'former@example.com', password: 'Stored1Secret')

      DataCycleCore::N8nAccount.sign_in(@user, service: @n8n)

      assert_equal [[:sign_in, 'former@example.com', 'Stored1Secret']], @n8n.calls
    end

    test 'the first MCP request has n8n create a key as the user, and the key is stored encrypted' do
      account = DataCycleCore::N8nAccount.create!(user: @user, n8n_user_id: 'n8n-user-id', email: @user.email, password: 'Stored1Secret')

      response = account.call_mcp(:post, '{}', { 'Accept' => 'text/event-stream' }, service: @n8n)

      assert_equal 200, response.status
      assert_equal [
        [:sign_in, @user.email, 'Stored1Secret'],
        [:rotate_mcp_api_key, 'n8n-user-id'],
        [:call_mcp, 'mcp-key-1', :post, '{}', { 'Accept' => 'text/event-stream' }]
      ], @n8n.calls
      assert_equal 'mcp-key-1', account.reload.mcp_api_key
      assert_not_includes account.mcp_api_key_ciphertext, 'mcp-key-1'
    end

    test 'a later MCP request takes the stored key' do
      account = DataCycleCore::N8nAccount.create!(user: @user, n8n_user_id: 'n8n-user-id', email: @user.email, password: 'Stored1Secret', mcp_api_key: 'stored-key')

      account.call_mcp(:post, '{}', {}, service: @n8n)

      assert_equal [[:call_mcp, 'stored-key', :post, '{}', {}]], @n8n.calls
    end

    test 'a key n8n refuses is renewed, and the request repeated with the new one' do
      account = DataCycleCore::N8nAccount.create!(user: @user, n8n_user_id: 'n8n-user-id', email: @user.email, password: 'Stored1Secret', mcp_api_key: 'stored-key')

      assert_equal 200, account.call_mcp(:post, '{}', {}, service: FakeN8n.new(refused_keys: ['stored-key'])).status
      assert_equal 'mcp-key-1', account.reload.mcp_api_key
    end

    test 'the request is repeated only once, even when n8n refuses the renewed key too' do
      account = DataCycleCore::N8nAccount.create!(user: @user, n8n_user_id: 'n8n-user-id', email: @user.email, password: 'Stored1Secret', mcp_api_key: 'stored-key')
      n8n = FakeN8n.new(refused_keys: ['stored-key', 'mcp-key-1'])

      assert_equal 401, account.call_mcp(:post, '{}', {}, service: n8n).status
      assert_equal ['stored-key', 'mcp-key-1'], n8n.calls.select { |call| call.first == :call_mcp }.map(&:second)
    end

    # what a request finds that sent the same refused key as another one, which renewed it first
    test 'a key renewed by another request meanwhile is taken instead of renewed again' do
      account = DataCycleCore::N8nAccount.create!(user: @user, n8n_user_id: 'n8n-user-id', email: @user.email, password: 'Stored1Secret', mcp_api_key: 'stored-key')
      DataCycleCore::N8nAccount.find(account.id).update!(mcp_api_key: 'renewed-key')
      n8n = FakeN8n.new(refused_keys: ['stored-key'])

      account.call_mcp(:post, '{}', {}, service: n8n)

      assert_equal [[:call_mcp, 'stored-key', :post, '{}', {}], [:call_mcp, 'renewed-key', :post, '{}', {}]], n8n.calls
    end

    test 'only a session of the own n8n account belongs to the user' do
      DataCycleCore::N8nAccount.create!(user: @user, n8n_user_id: 'n8n-user-id', email: @user.email, password: 'Stored1Secret')

      assert DataCycleCore::N8nAccount.session_of?(@user, n8n_token('n8n-user-id'))
      assert_not DataCycleCore::N8nAccount.session_of?(@user, n8n_token('previous-n8n-id'))
      assert_not DataCycleCore::N8nAccount.session_of?(@user, nil)
      assert_not DataCycleCore::N8nAccount.session_of?(@user, 'not-a-token')
    end
  end
end
