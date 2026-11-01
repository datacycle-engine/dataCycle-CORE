# frozen_string_literal: true

module DataCycleCore
  # Open WebUI's API, called as one of its users. A session of the user's own comes from Open WebUI's
  # token exchange, which takes an access token dataCycle issued to Open WebUI's OAuth client
  # (DataCycleCore::OpenWebuiChats) and checks it with dataCycle: by introspection for the client it
  # was issued to, and at /oauth/userinfo for the user, whose role it maps as at a sign in.
  class OpenWebuiService
    class Error < StandardError; end
    # Open WebUI no longer takes a session it issued, e.g. once it expired or the user signed out
    # everywhere.
    class SessionRefused < Error; end

    # @!attribute token [String] the JWT Open WebUI's API takes as bearer token
    # @!attribute expires_at [Integer, nil] Unix time, nil where Open WebUI's JWT_EXPIRES_IN is -1
    Session = Struct.new(:token, :expires_at)

    # @param connection [Faraday::Connection] Open WebUI as reached from inside the docker network
    def initialize(connection = nil)
      @connection = connection || Faraday.new(DataCycleCore::Feature::AiCockpit.openwebui_internal_url, request: { open_timeout: 2, timeout: 5 }) do |faraday|
        faraday.request :json
        faraday.response :json
      end
    end

    # Open WebUI answers 403 to a user it does not know, one who never signed in there. It answers 403
    # as well while the exchange is switched off (ENABLE_OAUTH_TOKEN_EXCHANGE), which says nothing
    # about the user, so the reason goes to the log. A token of any other client is a 400 and so an
    # error.
    #
    # @param token [String] an access token dataCycle issued to Open WebUI's OAuth client
    # @return [Session, nil] nil where Open WebUI has no session for the user
    def exchange_token(token)
      response = @connection.post('api/v1/auths/oauth/oidc/token/exchange', { token: })
      body = response.body.is_a?(Hash) ? response.body : {}
      return Session.new(body['token'], body['expires_at']) if response.success? && body['token'].present?
      raise Error, "Open WebUI answered the token exchange with #{response.status}" unless response.success? || response.status == 403

      Rails.logger.info("Open WebUI has no session for the token: #{response.status} #{body['detail'] || body['next_step']}")
      nil
    rescue Faraday::Error => e
      raise Error, "Open WebUI is unreachable: #{e.message}"
    end

    # Open WebUI's sidebar lists the same chats: pinned ones and those in folders among them, archived
    # ones not.
    #
    # @return [Array<Hash>] id, title and updated_at (Unix time) of the session's chats, the latest first
    def chats(session)
      Array.wrap(get('api/v1/chats/', session, page: 1, include_pinned: true, include_folders: true))
    end

    # @return [Hash] the chat with its messages below chat.history
    def chat(session, id)
      get("api/v1/chats/#{ERB::Util.url_encode(id)}", session)
    end

    private

    def get(path, session, params = nil)
      response = @connection.get(path, params, { 'Authorization' => "Bearer #{session.token}" })
      raise SessionRefused, "Open WebUI refused the session at GET /#{path}" if response.status == 401
      raise Error, "Open WebUI answered GET /#{path} with #{response.status}" unless response.success?

      response.body
    rescue Faraday::Error => e
      raise Error, "Open WebUI is unreachable: #{e.message}"
    end
  end
end
