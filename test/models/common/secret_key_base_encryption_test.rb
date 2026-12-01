# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Common
    class SecretKeyBaseEncryptionTest < DataCycleCore::TestCases::ActiveSupportTestCase
      # N8nAccount and N8nPublicApiKey stored their values with these keys before they took this
      # concern: a key derived any other way would leave those values unreadable.
      test 'reads the values stored with the keys the models derived themselves' do
        account = DataCycleCore::N8nAccount.new(
          password_ciphertext: encrypt('DataCycleCore::N8nAccount#password', 'Stored1Secret'),
          mcp_api_key_ciphertext: encrypt('DataCycleCore::N8nAccount#mcp_api_key', 'mcp-key')
        )
        key = DataCycleCore::N8nPublicApiKey.new(api_key_ciphertext: encrypt('DataCycleCore::N8nPublicApiKey#api_key', 'api-key'))

        assert_equal ['Stored1Secret', 'mcp-key', 'api-key'], [account.password, account.mcp_api_key, key.api_key]
      end

      test 'a blank value is stored as NULL and read as nil' do
        account = DataCycleCore::N8nAccount.new(password: '', mcp_api_key: nil)

        assert_equal [nil, nil, nil, nil], [account.password_ciphertext, account.mcp_api_key_ciphertext, account.password, account.mcp_api_key]
      end

      test 'a value stored under another secret_key_base raises on reading' do
        other_key = ActiveSupport::KeyGenerator.new('another secret_key_base', iterations: 1000).generate_key('DataCycleCore::N8nPublicApiKey#api_key', ActiveSupport::MessageEncryptor.key_len)
        key = DataCycleCore::N8nPublicApiKey.new(api_key_ciphertext: ActiveSupport::MessageEncryptor.new(other_key).encrypt_and_sign('api-key'))

        assert_raises(ActiveSupport::MessageEncryptor::InvalidMessage) { key.api_key }
      end

      private

      def encrypt(salt, value)
        ActiveSupport::MessageEncryptor.new(Rails.application.key_generator.generate_key(salt, ActiveSupport::MessageEncryptor.key_len)).encrypt_and_sign(value)
      end
    end
  end
end
