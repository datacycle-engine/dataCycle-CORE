# frozen_string_literal: true

module DataCycleCore
  # What the instance's OpenRouter key has spent, of the credit limit set on it at openrouter.ai or,
  # without one, in the month, which the AI cockpit's start page shows ("Auf einen Blick"). Open WebUI
  # chats with that key, and n8n too unless it has one of its own (datacycle-docker's
  # N8N_OPENROUTER_API_KEY). OpenRouter knows the key, not the users behind it, so this is everyone's
  # usage. Its credits are US dollars.
  class OpenRouterUsage
    URL = 'https://openrouter.ai/api/v1/key'
    # the variable the embedding feature reads OpenRouter's key from as well
    KEY_VARIABLE = 'OPENROUTER_API_KEY'
    CACHE_KEY = 'data_cycle_core/open_router_usage'

    # @!attribute spent [Float] US dollars spent in the period
    # @!attribute limit [Float, nil] US dollars, nil for a key without a limit
    # @!attribute period [String, nil] the period spent covers, in UTC: "daily", "weekly" or "monthly"
    #   as the limit resets, "monthly" without a limit; nil for a limit that never resets
    Usage = Struct.new(:spent, :limit, :period) do
      # @return [Integer, nil] e.g. 62, past 100 once the spending runs over the limit; nil without a
      #   limit
      def percent
        (100 * spent / limit).round if limit
      end
    end

    # Every user sees the same figure, so OpenRouter is asked once for all of them every five minutes,
    # and again a minute after a request that failed.
    #
    # @param key [String, nil] OpenRouter's API key
    # @return [Usage, nil] nil without a key and while OpenRouter does not answer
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

    # A key without a limit, or with a limit of 0, spends the credits OpenRouter counts as its
    # usage_monthly, those of the current UTC month.
    #
    # @return [Array(Float, Float, String), Array(Float, nil, String), nil] spent, limit and period of a
    #   Usage, nil for an answer that tells neither
    def spending
      data = Hash(@connection.get(URL, nil, { 'Authorization' => "Bearer #{@key}" }).body.try(:dig, 'data'))
      limit = data['limit'].to_f
      return [(limit - data['limit_remaining'].to_f).clamp(0, nil), limit, data['limit_reset']] if limit.positive?

      month = data['usage_monthly']
      [month.to_f, nil, 'monthly'] if month.is_a?(Numeric)
    end
  end
end
