# frozen_string_literal: true

module DataCycleCore
  # What the instance's OpenRouter key has spent of the credit limit set on it at openrouter.ai, which
  # the AI cockpit's start page shows ("Auf einen Blick"). Open WebUI chats with that key, and n8n too
  # unless it has one of its own (datacycle-docker's N8N_OPENROUTER_API_KEY). OpenRouter knows the key,
  # not the users behind it, so this is everyone's usage. Its credits are US dollars.
  class OpenRouterUsage
    URL = 'https://openrouter.ai/api/v1/key'
    # the variable the embedding feature reads OpenRouter's key from as well
    KEY_VARIABLE = 'OPENROUTER_API_KEY'
    CACHE_KEY = 'data_cycle_core/open_router_usage'

    # @!attribute spent [Float] US dollars spent in the current period of the limit
    # @!attribute limit [Float] US dollars
    # @!attribute period [String, nil] "daily", "weekly" or "monthly", in UTC; nil for a limit that
    #   never resets
    Usage = Struct.new(:spent, :limit, :period) do
      # @return [Integer] e.g. 62, past 100 once the spending runs over the limit
      def percent
        (100 * spent / limit).round
      end
    end

    # Every user sees the same figure, so OpenRouter is asked once for all of them every five minutes,
    # and again a minute after a request that failed.
    #
    # @param key [String, nil] OpenRouter's API key
    # @return [Usage, nil] nil without a key, for a key without a limit, and while OpenRouter does not
    #   answer
    def self.current(key: ENV.fetch(KEY_VARIABLE, nil))
      return if key.blank?

      cached = Rails.cache.fetch(CACHE_KEY, expires_in: 5.minutes) do |_, options|
        new(key).spending
      rescue Faraday::Error => e
        Rails.logger.warn("OpenRouter's key usage is unavailable: #{e.message}")
        options.expires_in = 1.minute
        nil
      end

      Usage.new(*cached) if cached
    end

    # @param key [String]
    # @param connection [Faraday::Connection] openrouter.ai, a test adapter in tests
    def initialize(key, connection: nil)
      @key = key
      @connection = connection || Faraday.new(request: { open_timeout: 2, timeout: 3 }) do |faraday|
        faraday.response :raise_error
        faraday.response :json
      end
    end

    # @return [Array(Float, Float, String), nil] spent, limit and period of a Usage, nil for a key
    #   without a limit
    def spending
      data = Hash(@connection.get(URL, nil, { 'Authorization' => "Bearer #{@key}" }).body.try(:dig, 'data'))
      limit = data['limit'].to_f
      return unless limit.positive?

      [(limit - data['limit_remaining'].to_f).clamp(0, nil), limit, data['limit_reset']]
    end
  end
end
