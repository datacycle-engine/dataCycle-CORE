# frozen_string_literal: true

module DataCycleCore
  # n8n's REST API below /rest, called the way n8n's own editor calls it: sign in with email and
  # password, invite a member, accept an invitation, renew a user's MCP key, replace a key of n8n's
  # public API (DataCycleCore::N8nPublicApi). Beside it n8n's instance MCP server (/mcp-server/http),
  # which serves the workflows of the user an MCP key belongs to, and the webhooks of published
  # workflows (/webhook), DataCycleCore::N8nStarter's among them. None of it needs an n8n license,
  # unlike the user endpoints of n8n's public API (users.handler.ee.js).
  class N8nService
    class Error < StandardError; end

    # the name n8n gives its session cookie
    COOKIE = 'n8n-auth'
    COOKIE_IN_HEADER = /(?:\A|[\s,;])#{COOKIE}=([^;]+)/

    # n8n's session cookie, a JWT that names the n8n user (`id`) and expires with the session (`exp`).
    Session = Struct.new(:token) do
      # @return [String]
      def n8n_user_id
        payload['id']
      end

      # @param n8n_user_id [String, nil]
      # @return [Boolean] false for a cookie that is no JWT, too
      def of?(n8n_user_id)
        n8n_user_id.present? && payload['id'] == n8n_user_id
      rescue JWT::DecodeError
        false
      end

      # @return [ActiveSupport::TimeWithZone]
      def expires_at
        Time.zone.at(payload['exp'])
      end

      private

      # n8n alone holds the signing key, so the claims are read here, not verified.
      def payload
        @payload ||= JWT.decode(token, nil, false).first
      end
    end

    # @param connection [Faraday::Connection] n8n as reached from inside the docker network
    # @param mcp_connection [Faraday::Connection] the same, for MCP requests passed on as they are
    def initialize(connection = nil, mcp_connection: nil)
      @connection = connection || Faraday.new(DataCycleCore::Feature::AiCockpit.n8n_internal_url, request: { timeout: 10 }) do |faraday|
        faraday.request :json
        faraday.response :json
      end
      @mcp_connection = mcp_connection || Faraday.new(DataCycleCore::Feature::AiCockpit.n8n_internal_url, request: { timeout: 30 })
    end

    # @return [Session]
    def sign_in(email, password)
      session_from(post('rest/login', { emailOrLdapLoginId: email, password: }))
    end

    # Invites the email as an n8n member. n8n sends no mail, so it answers with the link that accepts
    # the invitation, but leaves out an email whose account is active already.
    #
    # @param owner [Session] a session of the instance owner
    # @return [String] the token of the invitation
    def invite(owner, email)
      invitations = Array.wrap(post('rest/invitations', [{ email:, role: 'global:member' }], owner).body['data'])
      url = invitations.find { |invitation| invitation.dig('user', 'email') == email }&.dig('user', 'inviteAcceptUrl')
      raise Error, "n8n has an active account for #{email} already" if url.blank?

      Rack::Utils.parse_query(URI.parse(url).query)['token']
    end

    # @return [Session] the first session of the invited user
    def accept_invitation(token, first_name:, last_name:, password:)
      session_from(post('rest/invitations/accept', { token:, firstName: first_name, lastName: last_name, password: }))
    end

    # Has n8n create a new MCP key for the session's user, which retires the previous one. n8n shows a
    # key in full only when it creates it.
    #
    # @return [String]
    def rotate_mcp_api_key(session)
      key = post('rest/mcp/api-key/rotate', {}, session).body.dig('data', 'apiKey')
      raise Error, 'n8n answered without an MCP key' if key.blank?

      key
    end

    # Has n8n create a key of its public API for the session's user. n8n takes a label once per user, so
    # the user's keys of that label go first - one dataCycle lost, or one n8n refuses. n8n shows a key
    # in full only when it creates it.
    #
    # @param label [String] what the key is called in the user's API settings in n8n
    # @param scopes [Array<String>] what the key may do, e.g. ["workflow:read"]; n8n refuses a scope
    #   the user's role does not have
    # @return [String]
    def replace_api_key(session, label:, scopes:)
      # an owner sees everyone's keys unless asked for their own, and the label filter matches a part
      keys = request(:get, "rest/api-keys?#{{ ownership: 'mine', label: }.to_query}", nil, session).body.dig('data', 'items')
      Array.wrap(keys)
        .select { |key| key['label'] == label && key['userId'] == session.n8n_user_id }
        .each { |key| request(:delete, "rest/api-keys/#{ERB::Util.url_encode(key['id'])}", nil, session) }

      key = post('rest/api-keys', { label:, scopes:, expiresAt: nil }, session).body.dig('data', 'rawApiKey')
      raise Error, 'n8n answered without an API key' if key.blank?

      key
    end

    # @return [String] the id of the project in n8n that belongs to the session's user alone
    def personal_project_id(session)
      id = request(:get, 'rest/projects/personal', nil, session).body.dig('data', 'id')
      raise Error, 'n8n answered without a personal project' if id.blank?

      id
    end

    # Calls a production webhook of a published workflow.
    #
    # @param path [String] the webhook node's path, e.g. datacycle-starter-3f2b…
    # @return [Faraday::Response] n8n's answer, whatever its status; 404 for a path no published
    #   workflow serves
    def call_webhook(path, body, headers)
      @connection.post("webhook/#{ERB::Util.url_encode(path)}", body, headers)
    rescue Faraday::Error => e
      raise Error, "n8n is unreachable: #{e.message}"
    end

    # @param method [Symbol] :get, :post or :delete
    # @param headers [Hash{String => String}] the MCP request's own, e.g. Accept and MCP-Protocol-Version
    # @return [Faraday::Response] n8n's answer to the owner of api_key, its body unparsed
    def call_mcp(api_key, method, body, headers)
      @mcp_connection.run_request(method, 'mcp-server/http', body, headers.merge('Authorization' => "Bearer #{api_key}"))
    rescue Faraday::Error => e
      raise Error, "n8n is unreachable: #{e.message}"
    end

    private

    def post(path, body, session = nil)
      request(:post, path, body, session)
    end

    def request(method, path, body, session = nil)
      response = @connection.run_request(method, path, body, session && { 'Cookie' => "#{COOKIE}=#{session.token}" })
      return response if response.success?

      raise Error, "n8n answered #{method.upcase} /#{path} with #{response.status}: #{response.body.try(:dig, 'message')}"
    rescue Faraday::Error => e
      raise Error, "n8n is unreachable: #{e.message}"
    end

    def session_from(response)
      token = response.headers['set-cookie'].to_s[COOKIE_IN_HEADER, 1]
      raise Error, 'n8n set no session cookie' if token.blank?

      Session.new(token)
    end
  end
end
