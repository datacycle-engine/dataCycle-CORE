# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # The check service between an authorized field and the ai_lector backend: what the model is sent,
  # when it is not asked at all, what is cached under which key, and how its failures surface.
  # The backend is a counting fake and the cache a MemoryStore, so every assertion about a model
  # call is a count rather than a log line.
  class CompliancePixieCheckServiceTest < DataCycleCore::TestCases::ActiveSupportTestCase
    FEATURE = Feature::CompliancePixie
    RICH = { 'type' => 'string', 'ui' => { 'edit' => { 'type' => 'text_editor', 'options' => { 'data-size' => 'default' } } } }.freeze
    RICH_FULL = RICH.deep_merge('ui' => { 'edit' => { 'options' => { 'data-size' => 'full' } } }).freeze
    PLAIN = { 'type' => 'string' }.freeze
    CHECK = { 'title' => 'EmpCo-Prüfung', 'prompt' => 'Prüfe in %{locale} für %{ui_locale}.' }.freeze # rubocop:disable Style/FormatStringToken -- ai_lector prompts use %{locale}

    # Stands in for an ai_lector instance: formats the prompt like Base#formatted_prompt and answers
    # with +answer+ (a Hash, or an exception to raise), counting the calls it receives.
    class Lector
      attr_reader :calls

      def initialize(answer, source)
        @answer = answer
        @source = source
        @calls = []
      end

      def formatted_prompt(prompt) = format(prompt, locale: 'Deutsch', ui_locale: 'Deutsch')

      def external_source = @source

      def get_json_response(prompt:, text:)
        @calls << { prompt:, text: }
        raise @answer if @answer.is_a?(Exception)

        @answer
      end
    end

    ExternalSource = Struct.new(:identifier, :credentials, :default_options)

    setup do
      @source = ExternalSource.new('openrouter-compliance', { 'ai_model' => 'meta-llama/llama-3.3-70b-instruct', 'key' => 'secret-1', 'max_tokens' => 2000 }, { 'endpoint' => 'OpenRouter::Endpoint' })
      @answer = { 'findings' => [{ 'quote' => 'nachhaltiges Hotel', 'rule' => 'Allgemeine Umweltaussage', 'explanation' => 'Ohne Beleg.', 'suggestion' => 'Hotel', 'needs_evidence' => true }] }
    end

    def field(definition: RICH, editable: true, locale: 'de')
      root = Thing.new(template_name: 'POI')
      FEATURE::Field.new(root:, owner: root, embedded_path: [], key: 'description', definition:, locale:, labels: ['Beschreibung'], editable:, source_system: nil)
    end

    # Runs the block with a fresh cache and a fake backend answering +answer+; returns the fake.
    def with_backend(answer = @answer, cache: ActiveSupport::Cache::MemoryStore.new, config: {})
      lector = Lector.new(answer, @source)
      configuration = FEATURE.configuration.merge('max_text_length' => 20_000, 'result_expires_in_days' => 14).merge(config)

      Rails.stub(:cache, cache) do
        Feature::AiLector.stub(:new, ->(**) { lector }) do
          FEATURE.stub(:configuration, ->(*) { configuration }) do
            yield lector
          end
        end
      end
      lector
    end

    def check(text, field: self.field, check: CHECK, check_id: 'empco', ui_locale: 'de', user: nil)
      FEATURE::CheckService.new(field:, check_id:, check:, text:, user:, ui_locale:).call
    end

    def error_code
      yield
      nil
    rescue FEATURE::RequestError => e
      e.code
    end

    test 'rich text reaches the model with its paragraphs, entities and line breaks intact' do
      source = "<p>Erste Zeile.</p><p>Tom &amp; Jerry&nbsp;wandern<br>gern.</p><ul><li>grün</li><li>blau</li></ul><script>x()</script>\r\n"
      lector = with_backend do
        check(source, field: field(definition: RICH_FULL))
        check(source)
      end

      assert_equal "Erste Zeile.\n\nTom & Jerry wandern\ngern.\n\ngrün\n\nblau", lector.calls.first[:text]
      # a default field keeps no lists, so neither does what its check sends
      assert_equal "Erste Zeile.\n\nTom & Jerry wandern\ngern.\n\ngrünblau", lector.calls.second[:text]
      assert_equal 'Prüfe in %{locale} für %{ui_locale}.', lector.calls.first[:prompt] # rubocop:disable Style/FormatStringToken -- ai_lector prompts use %{locale}
    end

    test 'a plain string is sent literally' do
      lector = with_backend { check("<b>grün</b>\r\nund blau  ", field: field(definition: PLAIN)) }

      assert_equal "<b>grün</b>\nund blau", lector.calls.first[:text]
    end

    test 'an empty text is answered without the model' do
      lector = with_backend do
        result = check('<p> &nbsp;<br></p>')

        assert_equal 'empty', result[:state]
        assert_empty result[:findings]
      end

      assert_empty lector.calls
    end

    test 'the length limit counts characters of the model text and refuses without truncating' do
      lector = with_backend(config: { 'max_text_length' => 10 }) do
        assert_nil(error_code { check('<p><strong>ÄÖÜäöüßéèê</strong></p>') })
        assert_equal('text_too_long', error_code { check('<p>ÄÖÜäöüßéèêx</p>') })
      end

      assert_equal 1, lector.calls.size
    end

    test 'the result carries placed findings and the context the review needs' do
      with_backend do
        result = check('<p>Unser nachhaltiges Hotel.</p>')

        assert_equal 'findings', result[:state]
        assert_equal 'submitted', result[:value_source]
        assert_equal '<p>Unser nachhaltiges Hotel.</p>', result[:original_value]
        assert_equal '<p>Unser <span class="dc-compliance-finding" data-finding="f1">nachhaltiges Hotel</span>.</p>', result[:marked_html]
        assert_equal ['f1', 'marked', true, true], result[:findings].first.values_at('id', 'placement', 'selectable', 'needs_evidence')
        assert_equal FEATURE::Field.digest('de', '<p>Unser nachhaltiges Hotel.</p>'), result[:input_digest]
        assert_nil result[:saved_value_digest]
      end
    end

    test 'unknown keys are dropped and wrong types reject the whole answer uncached' do
      extra = { 'findings' => [{ 'quote' => 'nachhaltiges Hotel', 'html' => '<img>', 'suggestion' => nil }], 'debug' => true }

      with_backend(extra) do
        assert_equal [['quote', 'suggestion', 'id', 'placement', 'manual_reason', 'selectable']], check('<p>Unser nachhaltiges Hotel.</p>')[:findings].map(&:keys)
      end

      [{ 'findings' => [{ 'quote' => 7 }] }, { 'findings' => [{ 'quote' => 'x', 'needs_evidence' => 'true' }] }, { 'findings' => 'none' }, {}].each do |answer|
        lector = with_backend(answer) do
          2.times { assert_equal('invalid_provider_response', error_code { check('<p>Unser nachhaltiges Hotel.</p>') }) }
        end

        assert_equal 2, lector.calls.size, "expected #{answer} not to be cached"
      end
    end

    test 'a clean answer is cached and reused across users, modes and formatting' do
      cache = ActiveSupport::Cache::MemoryStore.new
      admin = User.find_by(email: 'admin@datacycle.at')
      guest = User.find_by(email: 'guest@datacycle.at')
      lector = with_backend({ 'findings' => [] }, cache:) do
        assert_equal 'clean', check('<p>Unser Hotel liegt im Tal.</p>', user: admin)[:state]
        assert_equal 'clean', check('<p><strong>Unser Hotel</strong> liegt im Tal.</p>', user: guest)[:state]
      end

      assert_equal 1, lector.calls.size
    end

    test 'one cached answer is placed against each formatting separately' do
      cache = ActiveSupport::Cache::MemoryStore.new
      lector = with_backend(cache:) do
        assert_equal 'marked', check('<p>Unser nachhaltiges Hotel.</p>')[:findings].first['placement']
        assert_equal 'cross_node', check('<p>Unser nachhaltiges <em>Hotel</em>.</p>')[:findings].first['manual_reason']
      end

      assert_equal 1, lector.calls.size
    end

    test 'a cached answer expires after the configured days' do
      cache = ActiveSupport::Cache::MemoryStore.new
      lector = with_backend(cache:) do
        travel_to Time.zone.local(2026, 10, 20, 10) do
          check('<p>Unser nachhaltiges Hotel.</p>')
        end
        travel_to Time.zone.local(2026, 11, 2, 10) do
          check('<p>Unser nachhaltiges Hotel.</p>')
        end
        travel_to Time.zone.local(2026, 11, 4, 11) do
          check('<p>Unser nachhaltiges Hotel.</p>')
        end
      end

      assert_equal 2, lector.calls.size
    end

    test 'text, prompt, model, endpoint, check and locales each get their own entry; the key does not' do
      cache = ActiveSupport::Cache::MemoryStore.new
      text = '<p>Unser nachhaltiges Hotel.</p>'
      lector = with_backend(cache:) do
        check(text)
        check(text)
        check('<p>Unser nachhaltiges Haus.</p>')
        check(text, check: CHECK.merge('prompt' => 'Andere Regeln, %{locale}.')) # rubocop:disable Style/FormatStringToken -- ai_lector prompts use %{locale}
        check(text, check_id: 'house_style')
        check(text, ui_locale: 'en')
        check(text, field: field(locale: 'en'))
        @source.credentials['ai_model'] = 'anthropic/claude-sonnet'
        check(text)
        @source.default_options['endpoint'] = 'DeepInfra::Endpoint'
        check(text)
        @source.credentials['key'] = 'secret-2'
        check(text)
        @source.identifier = 'openrouter-compliance-strict'
        check(text)
        @source.credentials['max_tokens'] = 4000
        check(text)
        @source.credentials['response_format'] = { 'type' => 'json_schema' }
        check(text)
        @source.credentials['provider'] = { 'order' => ['deepinfra'] }
        check(text)
        @source.credentials['host'] = 'https://eu.openrouter.ai/api/v1/'
        check(text)
      end

      # text, other text, prompt, check, UI locale, content locale, model, endpoint, identifier,
      # token limit, response format, provider routing and host each get their own entry. The API
      # key does not.
      assert_equal 13, lector.calls.size
    end

    test 'provider and configuration failures map to their codes and are not cached' do
      endpoint_error = DataCycleCore::Generic::Common::Error::EndpointError

      {
        Faraday::ConnectionFailed.new('upstream said: secret') => 'provider_unavailable',
        endpoint_error.new('no external system or client for the ai_lector', nil, :unknown_source) => 'configuration_unavailable',
        endpoint_error.new('the answer did not finish', nil, :unfinished) => 'invalid_provider_response'
      }.each do |error, code|
        lector = with_backend(error) do
          assert_equal(code, error_code { check('<p>Unser nachhaltiges Hotel.</p>') })
          raised = assert_raises(FEATURE::RequestError) { check('<p>Unser nachhaltiges Hotel.</p>') }

          assert_equal code, raised.code
          # a configuration fix is needed; an outage or an unusable answer may pass next time
          assert_equal code != 'configuration_unavailable', raised.retryable?
        end

        assert_equal 2, lector.calls.size
      end

      lector = with_backend { assert_equal('configuration_unavailable', error_code { check('<p>grün</p>', check: { 'prompt' => ' ' }) }) }

      assert_empty lector.calls
    end

    # ai_lector raises an EndpointError with the HTTP status of a refused request, or a status of its
    # own (see its README); a timeout or a lost connection is a Faraday::Error without one.
    test 'a failure a retry cannot fix asks for an administrator, an outage for patience' do
      endpoint_error = DataCycleCore::Generic::Common::Error::EndpointError

      { 400 => 'configuration_unavailable', 401 => 'configuration_unavailable', 402 => 'configuration_unavailable',
        403 => 'configuration_unavailable', 429 => 'provider_unavailable', 500 => 'provider_unavailable',
        503 => 'provider_unavailable', unknown_source: 'configuration_unavailable', invalid_source: 'configuration_unavailable',
        missing_key: 'configuration_unavailable', invalid_prompt: 'configuration_unavailable',
        unfinished: 'invalid_provider_response', invalid_response: 'invalid_provider_response' }.each do |status, code|
        with_backend(endpoint_error.new("#{status}, error loading data / prompt:secret", nil, status)) do
          error = assert_raises(FEATURE::RequestError) { check('<p>grün</p>') }

          assert_equal code, error.code, status.inspect
          assert_equal code != 'configuration_unavailable', error.retryable?
          assert_nil error.cause
        end
      end

      with_backend(Faraday::TimeoutError.new('timeout')) do
        assert_equal('provider_unavailable', error_code { check('<p>grün</p>') })
      end
    end

    # A missing key or system fails before ai_lector sends a request, so ai_lector logs nothing;
    # this line is all an administrator finds after an editor reads "an die Administration wenden".
    test 'a failed call leaves its status in the dataPixies log, never its message' do
      endpoint_error = DataCycleCore::Generic::Common::Error::EndpointError
      logged = []
      subscriber = ->(*, payload) { logged << payload }

      ActiveSupport::Notifications.subscribed(subscriber, 'datacycle.data.pixies') do
        with_backend(endpoint_error.new('no API key / prompt:secret', nil, :missing_key)) { error_code { check('<p>grün</p>') } }
        with_backend(endpoint_error.new('401, error loading data / prompt:secret', nil, 401)) { error_code { check('<p>grün</p>') } }
        with_backend(Faraday::TimeoutError.new('timeout')) { error_code { check('<p>grün</p>') } }
      end

      assert_equal [:missing_key, 401, nil], logged.pluck(:status)
      assert_equal ['configuration_unavailable', 'configuration_unavailable', 'provider_unavailable'], logged.pluck(:code)
      assert(logged.all? { |payload| payload[:method] == 'compliance_check' && payload[:check] == 'empco' && payload[:success] == false })
      assert_equal 'Faraday::TimeoutError', logged.last[:error]
      assert_not_includes logged.to_json, 'secret'
    end

    test 'broken configuration answers configuration_unavailable instead of a server error' do
      lector = with_backend do
        assert_equal('configuration_unavailable', error_code { check('<p>grün</p>', check: { 'prompt' => '100% %{unbekannt}' }) }) # rubocop:disable Style/FormatStringToken -- ai_lector prompts use %{locale}
      end
      [0, nil, '14', -1].each do |days|
        with_backend(config: { 'result_expires_in_days' => days }) do
          assert_equal('configuration_unavailable', error_code { check('<p>grün</p>') }, "expected TTL #{days.inspect} to be refused")
        end
      end

      assert_empty lector.calls
    end

    test 'a raw value far beyond the limit is refused before it is parsed' do
      lector = with_backend(config: { 'max_text_length' => 10 }) do
        assert_equal('text_too_long', error_code { check("<p>#{'<b></b>' * 20}</p>") })
      end

      assert_empty lector.calls
    end

    test 'a provider error does not travel along as the cause' do
      with_backend(Faraday::ConnectionFailed.new('upstream said: secret')) do
        error = assert_raises(FEATURE::RequestError) { check('<p>grün</p>') }

        assert_nil error.cause
      end
    end

    test 'an unexpected error is not disguised as a provider failure' do
      with_backend(ArgumentError.new('bug')) do
        assert_raises(ArgumentError) { check('<p>grün</p>') }
      end
    end

    test 'a rule key is shown with its label in the UI language, other wording as the model wrote it' do
      answer = { 'findings' => [
        { 'quote' => 'nachhaltiges Hotel', 'rule' => 'own_label', 'explanation' => 'Ohne Beleg.', 'suggestion' => 'Hotel', 'needs_evidence' => true },
        { 'quote' => 'Hotel', 'rule' => 'Eigene Kategorie', 'explanation' => 'Ohne Beleg.', 'suggestion' => 'Haus', 'needs_evidence' => false }
      ] }

      with_backend(answer) do
        rules = ->(ui_locale) { check('<p>Unser nachhaltiges Hotel.</p>', ui_locale:)[:findings].pluck('rule') }

        assert_equal ['Own sustainability labels', 'Eigene Kategorie'], rules.call('en')
        assert_equal ['Eigene Nachhaltigkeitssiegel', 'Eigene Kategorie'], rules.call('de')
      end
    end

    # A read-only field's final text is copied into its source system, so its findings select into
    # that copy; editable stays false, and apply refuses the field on the server anyway.
    test 'findings in a read-only field are selectable for the copy' do
      with_backend do
        result = check('<p>Unser nachhaltiges Hotel.</p>', field: field(editable: false))

        assert_equal [[false], [true]], [[result[:editable]], result[:findings].pluck('selectable')]
      end
    end
  end
end
