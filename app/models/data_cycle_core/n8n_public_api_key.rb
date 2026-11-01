# frozen_string_literal: true

module DataCycleCore
  # A key of n8n's public API (DataCycleCore::N8nPublicApi), one per n8n login: the n8n account of a
  # user (DataCycleCore::N8nAccount) or the instance owner (Feature::AiCockpit.n8n_owner_credentials),
  # who has no N8nAccount. The key lives in the database rather than in Rails.cache because creating
  # one takes a sign in, and n8n takes five of those per minute and email.
  #
  # The key shows in the login's API settings in n8n under LABEL. Deleted there, dataCycle creates a
  # new one with the next request, and so it does for a key of other SCOPES than the current ones.
  class N8nPublicApiKey < ApplicationRecord
    LABEL = 'dataCycle aiCockpit'

    # what the start page reads, switches and runs (DataCycleCore::AiCockpitWorkflows), and what sets up
    # the starter it runs workflows with (DataCycleCore::N8nStarter), nothing more
    SCOPES = [
      'workflow:list', 'workflow:read', 'workflow:create', 'workflow:update', 'workflow:activate', 'workflow:deactivate',
      'execution:list', 'execution:read', 'credential:create', 'credential:update'
    ].freeze

    class << self
      # Runs the block as the n8n login, once more with a new key when n8n refuses the stored one. The
      # block runs anew from its start, so it must not change anything in n8n before its first request.
      #
      # @param email [String] the login's email in n8n
      # @param password [String]
      # @yieldparam api [DataCycleCore::N8nPublicApi]
      # @yieldparam project_id [String] the login's personal project in n8n
      # @return [Object] what the block returns
      def use(email, password, service: DataCycleCore::N8nService.new, &)
        key = find_by(email:)
        key = renew(email, password, nil, service) unless key&.scopes == SCOPES
        key.run(&)
      rescue DataCycleCore::N8nPublicApi::Unauthorized
        renew(email, password, key.api_key, service).run(&)
      end

      private

      # Two requests that both found no key, or both found the refused one, would each replace it and
      # leave the other with a deleted one: under the lock on the email, the second one takes the key
      # the first stored.
      #
      # @param refused_key [String, nil] the key n8n refused, nil for one that is missing or has other
      #   scopes
      def renew(email, password, refused_key, service)
        one_at_a_time(name, email) do
          key = find_or_initialize_by(email:)
          next key unless key.new_record? || key.scopes != SCOPES || key.api_key == refused_key

          session = service.sign_in(email, password)
          key.update!(api_key: service.replace_api_key(session, label: LABEL, scopes: SCOPES), scopes: SCOPES, project_id: service.personal_project_id(session))
          key
        end
      end
    end

    # @return [String]
    def api_key
      encryptor.decrypt_and_verify(api_key_ciphertext)
    end

    # @param value [String] stored encrypted only
    def api_key=(value)
      self.api_key_ciphertext = encryptor.encrypt_and_sign(value)
    end

    # Runs the block with this key as it is; .use renews a refused one.
    #
    # @yieldparam api [DataCycleCore::N8nPublicApi]
    # @yieldparam project_id [String]
    def run
      yield DataCycleCore::N8nPublicApi.new(api_key), project_id
    end

    private

    # Derived from secret_key_base like the keys of DataCycleCore::N8nAccount: once that changes, a
    # stored key no longer decrypts, and its row has to be deleted for dataCycle to create a new one.
    def encryptor
      ActiveSupport::MessageEncryptor.new(Rails.application.key_generator.generate_key('DataCycleCore::N8nPublicApiKey#api_key', ActiveSupport::MessageEncryptor.key_len))
    end
  end
end
