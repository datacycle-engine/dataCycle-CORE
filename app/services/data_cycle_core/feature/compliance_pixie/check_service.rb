# frozen_string_literal: true

module DataCycleCore
  module Feature
    class CompliancePixie < Base
      # Checks one resolved field's text against one configured check. The controller has
      # authorized the field and validated the request before constructing it.
      #
      # Only validated findings are cached (#cache_key): the field descriptor, digests and marked
      # HTML are built per request from the value just read.
      class CheckService
        # Bumped whenever ResponseContract or placement-relevant normalization changes, so entries
        # validated under the old rules are not served until they expire.
        CACHE_VERSION = 'v1'
        # Raw value bound, in multiples of max_text_length: markup may legitimately outweigh its
        # text, but a 20 000 character limit should not parse megabytes first.
        RAW_FACTOR = 10
        # Failures a retry cannot fix, by the status of ai_lector's EndpointError: a refused request
        # or model (400), a wrong key (401, 403), used-up credits (402), and ai_lector's own for a
        # system, key or prompt that is missing or does not fit (see its README). The editor is told
        # to ask an administrator, who finds the status in the dataPixies log (#failed_call).
        CONFIGURATION_STATUSES = [400, 401, 402, 403, :unknown_source, :invalid_source, :missing_key, :invalid_prompt].freeze
        # An answer that came back but cannot be used: cut off, or no JSON object.
        RESPONSE_STATUSES = [:unfinished, :invalid_response].freeze

        # @param field [Field] authorized target
        # @param check_id [String] e.g. empco
        # @param check [Hash] that check's localized configuration (title, prompt, icon)
        # @param text [String, nil] submitted text, nil to check the stored value
        # @param user [DataCycleCore::User]
        # @param ui_locale [String, Symbol] locale of explanations and messages
        def initialize(field:, check_id:, check:, text:, user:, ui_locale:)
          @field = field
          @check_id = check_id
          @check = check
          @text = text
          @user = user
          @ui_locale = ui_locale.to_s
        end

        # @return [Hash] the check result
        # @raise [RequestError] text_too_long, configuration_unavailable, invalid_provider_response
        #   or provider_unavailable
        def call
          stored = @field.raw_value if @text.nil?
          source = @text.nil? ? stored.to_s : @text
          refuse_raw_length!(source)
          model_text = ModelText.call(source, @field.editor_kind, @field.editor_size)
          findings = model_text.empty? ? nil : with_rule_labels(findings_for(model_text))
          placement = FindingPlacement.new(source:, editor_kind: @field.editor_kind, editor_size: @field.editor_size).place(findings || [])

          result(@text.nil? ? stored : @text, placement, state_for(findings))
        end

        private

        # empty: nothing to check, no model call; clean: a valid answer without findings
        def state_for(findings)
          return 'empty' if findings.nil?

          findings.empty? ? 'clean' : 'findings'
        end

        def configuration
          @configuration ||= CompliancePixie.configuration(@field.owner, @field.key)
        end

        def maximum_length
          configuration['max_text_length'].to_i
        end

        def refuse_raw_length!(source)
          return unless maximum_length.positive? && source.length > maximum_length * RAW_FACTOR

          raise RequestError.new('text_too_long', { max_text_length: maximum_length, actual_text_length: source.length })
        end

        def findings_for(model_text)
          raise RequestError.new('text_too_long', { max_text_length: maximum_length, actual_text_length: model_text.length }) if maximum_length.positive? && model_text.length > maximum_length

          days = configuration['result_expires_in_days']
          raise RequestError, 'configuration_unavailable' unless @check['prompt'].is_a?(::String) && @check['prompt'].present? && days.is_a?(::Integer) && days.positive?

          lector = backend
          key = cache_key(lector, formatted_prompt(lector), model_text)

          Rails.cache.fetch(key, expires_in: days.days) do
            validated(lector.get_json_response(prompt: @check['prompt'], text: model_text))
          end
        rescue DataCycleCore::Generic::Common::Error::EndpointError => e
          raise RequestError, failed_call(e.status, e), cause: nil
        rescue Faraday::Error => e
          raise RequestError, failed_call(e.response_status, e), cause: nil
        end

        # The code for a failed model call, written to the dataPixies log with its status first:
        # ai_lector logs only the requests it sends, so a missing key or system (no
        # OPENROUTER_API_KEY on an instance) left the administrator nothing to find. The error's
        # message stays out, since it carries the prompt and the response body.
        #
        # @param status [Integer, Symbol, nil] see #provider_error_code
        # @param error [StandardError] whose class is logged
        # @return [String] the code
        def failed_call(status, error)
          code = provider_error_code(status)
          ActiveSupport::Notifications.instrument('datacycle.data.pixies', { method: 'compliance_check', check: @check_id, status:, error: error.class.name, code:, success: false })
          code
        end

        # The code an editor reads for a model call that failed with +status+: a timeout or a lost
        # connection has none and, like a rate limit or an outage, may pass on the next attempt.
        #
        # @param status [Integer, Symbol, nil] an HTTP status or one of ai_lector's
        # @return [String] configuration_unavailable, invalid_provider_response or provider_unavailable
        def provider_error_code(status)
          return 'configuration_unavailable' if CONFIGURATION_STATUSES.include?(status)
          return 'invalid_provider_response' if RESPONSE_STATUSES.include?(status)

          'provider_unavailable'
        end

        # The model names a finding's category by its key in the check's :rules:
        # (general_unsupported), and the reviewer reads that key's label in the UI language, e.g.
        # "Own sustainability labels" for German text under an English UI: a model asked for the
        # label itself copied the heading of a German prompt. Labels are looked up after the cache,
        # so editing one needs no new answer. A key the check does not list, or a check without
        # :rules:, keeps the model's own wording.
        def with_rule_labels(findings)
          labels = CompliancePixie.offered_check(@field.owner, @field.key, @check_id, @ui_locale)&.dig('rules')
          return findings unless findings.present? && labels.is_a?(::Hash)

          labels = labels.to_h.stringify_keys
          findings.map { |finding| labels[finding['rule']].present? ? finding.merge('rule' => labels[finding['rule']]) : finding }
        end

        # A stray % or an unknown %{name} in a configured prompt is a configuration error, not a
        # server error.
        def formatted_prompt(lector)
          lector.formatted_prompt(@check['prompt'])
        rescue KeyError, ArgumentError
          raise RequestError, 'configuration_unavailable', cause: nil
        end

        def backend
          DataCycleCore::Feature['AiLector'].new(
            **(@field.root.persisted? ? { content_id: @field.root.id } : { template_name: @field.root.template_name }),
            locale: @field.locale,
            current_user: @user,
            external_source: configuration['external_source']
          )
        end

        def validated(response)
          result = ResponseContract.new.call(response)
          raise RequestError, 'invalid_provider_response' if result.failure?

          result.to_h[:findings].map(&:stringify_keys)
        end

        # compliance_pixie/v1/<check>/<settings digest>/<locale>/<ui locale>/<text digest>. The
        # settings digest covers everything that changes the answer: the formatted prompt, the
        # External System and its endpoint, model, token limit, response format and provider
        # options. It never covers the key, so rotating a key keeps every cached result.
        def cache_key(lector, prompt, model_text)
          source = lector.external_source
          credentials = source&.credentials.is_a?(::Hash) ? source.credentials.except('key', :key) : {}
          settings = {
            prompt:,
            external_system: source&.try(:identifier),
            endpoint: source&.default_options&.dig('endpoint'),
            credentials:
          }

          ['compliance_pixie', CACHE_VERSION, @check_id, digest(canonical(settings)), @field.locale, @ui_locale, Digest::SHA256.hexdigest(model_text)].join('/')
        end

        def canonical(value)
          case value
          when ::Hash then value.to_h { |key, entry| [key.to_s, canonical(entry)] }.sort.to_h
          when ::Array then value.map { |entry| canonical(entry) }
          else value
          end
        end

        def digest(value)
          Digest::SHA256.hexdigest(JSON.generate(value))
        end

        # @param source [String, nil] the checked value; nil for a stored field without one, so
        #   input_digest equals saved_value_digest
        def result(source, placement, state)
          {
            field: @field.descriptor,
            locale: @field.locale,
            ui_locale: @ui_locale,
            check: @check_id,
            value_source: @text.nil? ? 'stored' : 'submitted',
            saved_value_digest: @field.saved_value_digest,
            input_digest: Field.digest(@field.locale, source),
            original_value: placement[:original_html],
            editor_kind: @field.editor_kind,
            editor_size: @field.editor_size,
            editable: @field.editable,
            source_system: @field.source_system,
            state:,
            findings: placement[:findings],
            marked_html: placement[:marked_html]
          }
        end
      end
    end
  end
end
