# frozen_string_literal: true

module DataCycleCore
  module Feature
    class CompliancePixie < Base
      # A refused or failed compliance request, rendered as
      # { error: { code:, message:, retryable:, details: } } with the status its code maps to.
      # Request and permission refusals are raised before any cache or provider access, so they
      # never cost a model call; the provider codes report a call that failed.
      class RequestError < StandardError
        STATUSES = {
          'invalid_request' => :bad_request,
          'forbidden' => :forbidden,
          'feature_unavailable' => :forbidden,
          'not_found' => :not_found,
          'invalid_field' => :unprocessable_content,
          'invalid_check' => :unprocessable_content,
          'duplicate_field' => :unprocessable_content,
          'text_too_long' => :unprocessable_content,
          'validation_failed' => :unprocessable_content,
          'content_locked' => :conflict,
          'concurrent_update' => :conflict,
          'invalid_provider_response' => :bad_gateway,
          'provider_unavailable' => :service_unavailable,
          'configuration_unavailable' => :service_unavailable
        }.freeze

        attr_reader :code, :details

        # A request parameter as a Hash with indifferent access; anything else is invalid_request.
        #
        # @param value [ActionController::Parameters, Hash, Object]
        # @return [ActiveSupport::HashWithIndifferentAccess]
        def self.request_hash(value)
          value = value.to_unsafe_h if value.respond_to?(:to_unsafe_h)
          raise new('invalid_request') unless value.is_a?(::Hash)

          value.with_indifferent_access
        end

        # @param code [String] one of STATUSES' keys
        # @param details [Hash] public validation details only, e.g. { max_text_length: 20000 }
        def initialize(code, details = {})
          raise ArgumentError, "unknown compliance error code #{code}" unless STATUSES.key?(code)

          @code = code
          @details = details
          super(code)
        end

        # @return [Symbol] HTTP status
        def status
          STATUSES[code]
        end

        # Worth retrying unchanged: an outage, a model answer that failed the response contract
        # (the next answer may pass) and a write that met a concurrent save. Every other code
        # needs a different request or a configuration fix.
        #
        # @return [Boolean]
        def retryable?
          ['provider_unavailable', 'invalid_provider_response', 'concurrent_update'].include?(code)
        end

        # @param locale [String, Symbol] UI locale of the message
        # @return [Hash] the JSON body
        def response_body(locale:)
          { error: { code:, message: I18n.t("feature.compliance_pixie.errors.#{code}", locale:), retryable: retryable?, details: } }
        end
      end
    end
  end
end
