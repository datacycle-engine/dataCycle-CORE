# frozen_string_literal: true

module DataCycleCore
  # Accepts the OAuth access token of a dataCycle login on the tiles of the AI cockpit's start page
  # (AiCockpitController#chats, #workflows and the actions of a workflow), for a client that shows
  # them on a site of its own: the KI-Plattform's customer portal, to which its central dataCycle
  # instance hands a token of this instance carrying SCOPE (KiPlattformOauthClient). The portal
  # also creates users with it (Api::V4::UsersController#create). Only the routes config/routes.rb
  # draws for this strategy take it, so neither the start page itself nor the sign in to n8n, which
  # would hand the client the user's n8n session.
  #
  # The token acts as the user - it runs workflows with their n8n credentials, switches schedules,
  # reads chat titles and creates users where a user group lets them - so it needs a scope of its
  # own rather than the identity scopes of a login.
  class AiCockpitAccessTokenStrategy < OauthAccessTokenStrategy
    SCOPE = 'ai_cockpit'
    AUTHENTICATED_ENV_KEY = 'data_cycle_core.ai_cockpit_access_token'

    # A request this strategy signed in carries no session: Warden hands back the session's user
    # before it runs any strategy. So no foreign page can have sent it, and AiCockpitController skips
    # its CSRF check for it.
    #
    # @param request [ActionDispatch::Request]
    # @return [Boolean] whether the request's token signed it in
    def self.authenticated?(request)
      request.env[AUTHENTICATED_ENV_KEY].present?
    end

    # Marks the request for .authenticated?.
    def authenticate!
      super
      request.env[AUTHENTICATED_ENV_KEY] = true if successful?
    end
  end
end
