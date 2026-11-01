# frozen_string_literal: true

module DataCycleCore
  # The n8n account dataCycle signs a user in with (DataCycleCore::Feature::AiCockpit). dataCycle
  # creates it on the user's first visit, with a password that never leaves dataCycle, so the user has
  # no way into n8n but through dataCycle. The account's MCP key is what reaches its workflows from
  # Open WebUI's chats (DataCycleCore::N8nMcpController).
  class N8nAccount < ApplicationRecord
    belongs_to :user

    class << self
      # Signs the user in to n8n, creating their n8n account on the first call.
      #
      # @param user [DataCycleCore::User]
      # @return [DataCycleCore::N8nService::Session]
      def sign_in(user, service: DataCycleCore::N8nService.new)
        account = find_by(user:)
        return service.sign_in(account.email, account.password) if account

        sign_up(user, service)
      end

      # Whether an n8n session cookie belongs to the user's n8n account. The cookie outlives the
      # dataCycle session, so whoever signs in to dataCycle next in the same browser would otherwise
      # carry on in n8n as the previous user.
      #
      # @param user [DataCycleCore::User]
      # @param token [String, nil] the browser's n8n session cookie
      # @return [Boolean]
      def session_of?(user, token)
        DataCycleCore::N8nService::Session.new(token).of?(where(user:).pick(:n8n_user_id))
      end

      private

      # @return [DataCycleCore::N8nService::Session] the first session of the new n8n account
      def sign_up(user, service)
        password = random_password
        token = service.invite(service.sign_in(*DataCycleCore::Feature::AiCockpit.n8n_owner_credentials), user.email)
        session = service.accept_invitation(token, first_name: user.given_name.presence || user.email, last_name: user.family_name.presence || '-', password:)
        create!(user:, n8n_user_id: session.n8n_user_id, email: user.email, password:)
        session
      end

      # n8n takes 8 to 64 characters with at least one digit and one capital.
      def random_password
        loop do
          password = SecureRandom.alphanumeric(48)
          return password if password.match?(/\d/) && password.match?(/[A-Z]/)
        end
      end
    end

    # @return [String]
    def password
      encryptor(:password).decrypt_and_verify(password_ciphertext)
    end

    # @param value [String] stored encrypted only
    def password=(value)
      self.password_ciphertext = encryptor(:password).encrypt_and_sign(value)
    end

    # @return [String, nil] the key n8n's MCP server knows the account by, nil before the first #call_mcp
    def mcp_api_key
      encryptor(:mcp_api_key).decrypt_and_verify(mcp_api_key_ciphertext) if mcp_api_key_ciphertext.present?
    end

    # @param value [String] stored encrypted only
    def mcp_api_key=(value)
      self.mcp_api_key_ciphertext = encryptor(:mcp_api_key).encrypt_and_sign(value)
    end

    # Passes an MCP request on to n8n as this account (DataCycleCore::N8nMcpController). The MCP key
    # comes from n8n with the first request and anew once n8n refuses it, e.g. after the user rotated
    # it in n8n's settings.
    #
    # @param method [Symbol] :get, :post or :delete
    # @return [Faraday::Response]
    def call_mcp(method, body, headers, service: DataCycleCore::N8nService.new)
      key = mcp_api_key || renew_mcp_api_key(nil, service)
      response = service.call_mcp(key, method, body, headers)
      return response unless response.status == 401

      service.call_mcp(renew_mcp_api_key(key, service), method, body, headers)
    end

    private

    # A new key retires the previous one, so two requests that both found the refused key would
    # retire each other's: under the row lock, the second one takes the key the first stored.
    #
    # @param refused_key [String, nil] the key n8n refused, nil while none is stored
    def renew_mcp_api_key(refused_key, service)
      with_lock do
        update!(mcp_api_key: service.rotate_mcp_api_key(service.sign_in(email, password))) if mcp_api_key == refused_key
        mcp_api_key
      end
    end

    # The keys derive from secret_key_base: once that changes, dataCycle can no longer sign anyone in
    # to n8n, and their n8n accounts have to be deleted on both sides to be created anew.
    #
    # @param attribute [Symbol] :password or :mcp_api_key, each encrypted with a key of its own
    def encryptor(attribute)
      ActiveSupport::MessageEncryptor.new(Rails.application.key_generator.generate_key("DataCycleCore::N8nAccount##{attribute}", ActiveSupport::MessageEncryptor.key_len))
    end
  end
end
