# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class N8nPublicApiKeyTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include DataCycleCore::N8nTestHelper

    # records what dataCycle asks of n8n's REST API, the way DataCycleCore::N8nService answers
    class FakeN8n
      include DataCycleCore::N8nTestHelper

      attr_reader :calls

      def initialize
        @calls = []
      end

      def sign_in(email, password)
        @calls << [:sign_in, email, password]
        DataCycleCore::N8nService::Session.new(n8n_token('n8n-user-id'))
      end

      def replace_api_key(session, label:, scopes:)
        @calls << [:replace_api_key, session.n8n_user_id, label, scopes]
        "api-key-#{@calls.count { |call| call.first == :replace_api_key }}"
      end

      def personal_project_id(session)
        @calls << [:personal_project_id, session.n8n_user_id]
        'project-1'
      end
    end

    setup do
      @n8n = FakeN8n.new
    end

    # Runs the block with n8n's public API refusing the given keys, and returns the keys the block
    # was run with.
    def use(refused_keys: [], &block)
      keys = []
      api = lambda do |key|
        keys << key
        raise DataCycleCore::N8nPublicApi::Unauthorized, 'refused' if refused_keys.include?(key)

        key
      end

      DataCycleCore::N8nPublicApi.stub(:new, api) do
        DataCycleCore::N8nPublicApiKey.use('jane@example.com', 'Stored1Secret', service: @n8n) { |key, project_id| block&.call(key, project_id) || key }
      end
      keys
    end

    test 'the first use signs in to create a key with the scopes of the start page, and stores it encrypted' do
      project_ids = []
      use { |_key, project_id| project_ids << project_id }

      assert_equal [
        [:sign_in, 'jane@example.com', 'Stored1Secret'],
        [:replace_api_key, 'n8n-user-id', 'dataCycle aiCockpit', DataCycleCore::N8nPublicApiKey::SCOPES],
        [:personal_project_id, 'n8n-user-id']
      ], @n8n.calls
      assert_equal ['project-1'], project_ids
      key = DataCycleCore::N8nPublicApiKey.find_by!(email: 'jane@example.com')

      assert_equal ['api-key-1', 'project-1'], [key.api_key, key.project_id]
      assert_not_includes key.api_key_ciphertext, 'api-key-1'
    end

    test 'a later use takes the stored key without signing in' do
      DataCycleCore::N8nPublicApiKey.create!(email: 'jane@example.com', project_id: 'project-1', api_key: 'stored-key', scopes: DataCycleCore::N8nPublicApiKey::SCOPES)

      assert_equal ['stored-key'], use
      assert_empty @n8n.calls
    end

    # a key of a release that asked for less, which n8n would answer with 403 where it needs more
    test 'a key of other scopes is renewed before its first use' do
      DataCycleCore::N8nPublicApiKey.create!(email: 'jane@example.com', project_id: 'project-1', api_key: 'stored-key', scopes: ['workflow:read'])

      assert_equal ['api-key-1'], use
      assert_equal DataCycleCore::N8nPublicApiKey::SCOPES, DataCycleCore::N8nPublicApiKey.find_by!(email: 'jane@example.com').scopes
    end

    test 'a key n8n refuses is renewed, and the block runs once more with the new one' do
      DataCycleCore::N8nPublicApiKey.create!(email: 'jane@example.com', project_id: 'project-1', api_key: 'stored-key', scopes: DataCycleCore::N8nPublicApiKey::SCOPES)

      assert_equal ['stored-key', 'api-key-1'], use(refused_keys: ['stored-key'])
      assert_equal 'api-key-1', DataCycleCore::N8nPublicApiKey.find_by!(email: 'jane@example.com').api_key
    end

    test 'the block runs once more only, even when n8n refuses the renewed key too' do
      DataCycleCore::N8nPublicApiKey.create!(email: 'jane@example.com', project_id: 'project-1', api_key: 'stored-key', scopes: DataCycleCore::N8nPublicApiKey::SCOPES)

      assert_raises(DataCycleCore::N8nPublicApi::Unauthorized) { use(refused_keys: ['stored-key', 'api-key-1']) }
      assert_equal(1, @n8n.calls.count { |call| call.first == :replace_api_key })
    end

    # what a request finds that sent the same refused key as another one, which renewed it first
    test 'a key renewed by another request meanwhile is taken instead of renewed again' do
      key = DataCycleCore::N8nPublicApiKey.create!(email: 'jane@example.com', project_id: 'project-1', api_key: 'stored-key', scopes: DataCycleCore::N8nPublicApiKey::SCOPES)
      keys = []
      api = lambda do |api_key|
        keys << api_key
        return api_key unless api_key == 'stored-key'

        DataCycleCore::N8nPublicApiKey.find(key.id).update!(api_key: 'renewed-key')
        raise DataCycleCore::N8nPublicApi::Unauthorized, 'refused'
      end

      DataCycleCore::N8nPublicApi.stub(:new, api) do
        DataCycleCore::N8nPublicApiKey.use('jane@example.com', 'Stored1Secret', service: @n8n) { |api_key, _project_id| api_key }
      end

      assert_equal ['stored-key', 'renewed-key'], keys
      assert_empty @n8n.calls
    end
  end
end
