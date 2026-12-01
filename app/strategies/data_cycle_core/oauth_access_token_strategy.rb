# frozen_string_literal: true

module DataCycleCore
  # Accepts the OAuth access token of a dataCycle login as an MCP credential: Open WebUI forwards the
  # token its user signed in with (tool server auth type system_oauth), so a chat sees what that user
  # sees instead of what a shared technical token sees. Part of DataCycleCore::Feature::AiCockpit:
  # while that is disabled, Doorkeeper offers no `mcp` scope and this strategy takes no token at all.
  #
  # Only a token that passes .credential? counts, and only on the routes that name this strategy
  # (the MCP mounts and Open WebUI's tool server for n8n workflows, both in config/routes.rb). It is
  # registered with Warden but kept out of the default strategies, so the REST API and the backend
  # still refuse a login's token - its identity scopes promise no data access.
  class OauthAccessTokenStrategy < BaseStrategy
    SCOPE = 'mcp'

    # Doorkeeper lets an application registered without scopes request every scope the server offers,
    # so a client registered for sign-in only, with the scope field left blank, could ask for SCOPE
    # too. The application therefore has to be registered with SCOPE as well.
    #
    # @param application [Doorkeeper::Application, nil] the client the token is issued to
    # @param scopes [Doorkeeper::OAuth::Scopes] those of the token, or of the grant about to issue it
    # @return [Boolean] whether a token of application with scopes is a credential this strategy takes
    def self.credential?(application, scopes)
      DataCycleCore::Feature::AiCockpit.enabled? && application.present? && application.scopes.exists?(self::SCOPE) && scopes.exists?(self::SCOPE)
    end

    # The route constraint of the MCP mounts. Naming a strategy replaces Warden's defaults, so they
    # follow this one: a user's API token, the session and the rest keep working there.
    #
    # @param request [ActionDispatch::Request]
    # @return [DataCycleCore::User] throws :warden when no strategy authenticates the request
    def self.authenticate_route!(request)
      warden = request.env['warden']
      warden.authenticate!(warden_name, *warden.config.default_strategies(scope: :user), scope: :user)
    end

    # The route constraint of Open WebUI's tool server for n8n workflows, which takes this token and
    # nothing else: it acts in the user's n8n account, whose MCP server builds and runs workflows with
    # the user's stored credentials - nothing a user's API token, or a link from another site followed
    # with the session, should reach. Warden hands back the session's user before it runs a single
    # strategy, so this one runs on its own.
    #
    # @param request [ActionDispatch::Request]
    # @return [DataCycleCore::User] throws :warden unless the request carries such a token
    def self.authenticate_token_alone!(request)
      strategy = new(request.env, :user)
      strategy.authenticate! if strategy.valid?
      throw(:warden, scope: :user) unless strategy.successful?

      request.env['warden'].set_user(strategy.user, scope: :user, store: false)
    end

    # @return [Boolean] whether the request carries a bearer token, never while the feature is disabled
    def valid?
      DataCycleCore::Feature::AiCockpit.enabled? && valid_strategy? && Doorkeeper::OAuth::Token.from_bearer_authorization(request).present?
    end

    # @return [Boolean] false: every request of an MCP client brings its token along
    def store?
      false
    end

    # Doorkeeper::OAuth::Token.authenticate rather than a bare lookup: it also revokes the refresh
    # token this access token replaced, which Doorkeeper otherwise leaves valid for good.
    #
    # A token that is no valid MCP credential passes on instead of failing: the header may as well
    # carry a user's API token, which api_bearer_token resolves next.
    #
    # Doorkeeper applies a client's permission (OauthClient.authorized?) only when the user signs in,
    # and every refresh hands out the next refresh token, so the check runs again here: a user who
    # loses openwebui_chat loses Open WebUI's tools with it.
    def authenticate!
      access_token = Doorkeeper::OAuth::Token.authenticate(request, :from_bearer_authorization)
      return pass unless access_token&.accessible? && self.class.credential?(access_token.application, access_token.scopes)

      request.env['devise.skip_trackable'] = true
      user = DataCycleCore::User.find_by(id: access_token.resource_owner_id)
      return success!(user) if validate(user) && DataCycleCore::OauthClient.authorized?(access_token.application, user)

      fail!('invalid authentication token')
    end
  end
end
