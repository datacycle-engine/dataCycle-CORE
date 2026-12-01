# frozen_string_literal: true

module DataCycleCore
  # The client the KI-Plattform's central dataCycle instance signs the users of this instance in with,
  # so that they reach its customer portal with their account here (CustomerInstance in
  # data-cycle-ki-plattform, which repeats REDIRECT_URI and the scopes). It is no OauthClient: every
  # user of this instance may sign in through it, so no permission gates it, and it is redirected to
  # the central instance, the same on every instance. Its uid and secret come from CI variables of the
  # data-cycle GitLab group.
  #
  # dc:oauth:clients:upsert registers it on every start of web. It carries the ai_cockpit scope on
  # every instance: Doorkeeper checks a requested scope against the application's scopes alone, and
  # where the AI cockpit is disabled no route takes such a token (AiCockpitAccessTokenStrategy). The
  # central instance asks for the scope only where the discovery document lists it.
  module KiPlattformOauthClient
    NAME = 'KI-Plattform'
    REDIRECT_URI = 'https://ai-platform.datacycle.cloud/sso/callback'
    SCOPES = "openid email profile roles groups #{DataCycleCore::AiCockpitAccessTokenStrategy::SCOPE}".freeze
    UID_ENV = 'KI_PLATTFORM_OAUTH_CLIENT_ID'
    SECRET_ENV = 'KI_PLATTFORM_OAUTH_CLIENT_SECRET'

    class << self
      # @return [Array<String>] the environment variables still missing, empty once it can be registered
      def missing_environment
        [UID_ENV, SECRET_ENV].select { |key| ENV[key].blank? }
      end

      # Writes name, redirect URI, scopes, secret and trust on every run, as OauthClient#upsert! does.
      #
      # @return [Doorkeeper::Application]
      def upsert!
        Doorkeeper::Application
          .find_or_initialize_by(uid: ENV.fetch(UID_ENV))
          .tap { |application| application.update!(name: NAME, redirect_uri: REDIRECT_URI, scopes: SCOPES, secret: ENV.fetch(SECRET_ENV), confidential: true, trusted: true) }
      end
    end
  end
end
