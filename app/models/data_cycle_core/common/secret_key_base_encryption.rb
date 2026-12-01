# frozen_string_literal: true

module DataCycleCore
  module Common
    # Stores a secret that dataCycle has to hand on in clear, e.g. the password an N8nAccount signs in
    # to n8n with, encrypted in a column of its own: `password` reads and writes `password_ciphertext`.
    # Unlike Rails' `encrypts`, it needs no key configured beyond secret_key_base.
    #
    # Each attribute's key derives from secret_key_base and "<class name>#<attribute>", e.g.
    # "DataCycleCore::N8nAccount#password". Once secret_key_base changes or the class is renamed, a
    # value stored before no longer decrypts: its reader raises
    # ActiveSupport::MessageEncryptor::InvalidMessage, and each model says what has to happen then.
    module SecretKeyBaseEncryption
      extend ActiveSupport::Concern

      class_methods do
        # Defines a reader and a writer for each attribute. A blank value is stored as NULL and read
        # as nil.
        #
        # @param attributes [Array<Symbol>] e.g. :password, kept in password_ciphertext
        def encrypts_with_secret_key_base(*attributes)
          attributes.each do |attribute|
            column = :"#{attribute}_ciphertext"
            salt = "#{name}##{attribute}"

            define_method(attribute) do
              ciphertext = self[column]
              secret_key_base_encryptor(salt).decrypt_and_verify(ciphertext) if ciphertext.present?
            end

            define_method(:"#{attribute}=") do |value|
              self[column] = (secret_key_base_encryptor(salt).encrypt_and_sign(value) if value.present?)
            end
          end
        end
      end

      private

      # @param salt [String] "<class name>#<attribute>"
      def secret_key_base_encryptor(salt)
        ActiveSupport::MessageEncryptor.new(Rails.application.key_generator.generate_key(salt, ActiveSupport::MessageEncryptor.key_len))
      end
    end
  end
end
