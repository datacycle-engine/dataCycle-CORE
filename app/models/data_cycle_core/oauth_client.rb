# frozen_string_literal: true

module DataCycleCore
  # An OAuth client dataCycle provisions for one of its own services, as opposed to one a person
  # registers under /oauth/applications. The upsert task (dc:oauth:clients:upsert), the grant gate
  # (config/initializers/doorkeeper.rb) and the token check of the MCP mounts (OauthAccessTokenStrategy)
  # need the same facts about such a client, and all of them know it by its uid: a Doorkeeper
  # application's name is editable and not unique.
  #
  # A second client would have fallen THROUGH the grant gate - `next true unless
  # client.name == 'Grafana'` released every other client to every signed in user.
  class OauthClient
    # The roles claim rides on the `roles` scope (see the claims block in doorkeeper.rb), so a
    # client that maps dataCycle roles onto its own has to ask for it.
    IDENTITY_SCOPES = 'openid profile email roles'

    class << self
      # @return [Array<DataCycleCore::OauthClient>] every service dataCycle registers a client for
      def list
        @list ||= [
          new(
            name: 'Grafana',
            permission: :grafana_dashboards,
            env_prefix: 'GRAFANA_OAUTH',
            host_env: 'APP_HOST',
            callback_path: '/grafana/login/generic_oauth'
          ),
          # Open WebUI wires frontend and API to `/` and loses the prefix below a sub path
          # (open-webui discussions #6650 and #25797), so it runs on a host of its own instead of
          # below APP_HOST the way Grafana does.
          new(
            name: 'Open WebUI',
            permission: :openwebui_chat,
            env_prefix: 'OPENWEBUI_OAUTH',
            host_env: 'OPENWEBUI_HOST',
            callback_path: '/oauth/oidc/callback',
            # The token of the login is also what Open WebUI forwards to the MCP mounts for its
            # user, and those take no token without this scope.
            scopes: "#{IDENTITY_SCOPES} #{DataCycleCore::OauthAccessTokenStrategy::SCOPE}",
            feature: DataCycleCore::Feature::AiCockpit
          )
        ].freeze
      end

      # @param name [String] e.g. "Open WebUI"
      # @return [DataCycleCore::OauthClient, nil]
      def named(name)
        list.find { |client| client.name == name }
      end

      # @param application [Doorkeeper::Application]
      # @return [DataCycleCore::OauthClient, nil] nil for any other application, e.g. the KI-Plattform
      #   (KiPlattformOauthClient) or one registered under /oauth/applications, which is therefore not
      #   permission gated
      def for_application(application)
        list.find { |client| client.uid == application.uid }
      end

      # A client dataCycle provisions is released by the permission that also gates its menu link, so
      # link and SSO cannot drift apart. Any other application stays open to every signed in user.
      #
      # @param application [Doorkeeper::Application]
      # @param user [DataCycleCore::User]
      # @return [Boolean] whether user may use application
      def authorized?(application, user)
        permission = for_application(application)&.permission
        permission.nil? || user.can?(:show, permission)
      end
    end

    attr_reader :name, :permission, :env_prefix, :host_env, :callback_path, :scopes

    def initialize(name:, permission:, env_prefix:, host_env:, callback_path:, scopes: IDENTITY_SCOPES, feature: nil)
      @name = name
      @permission = permission
      @env_prefix = env_prefix
      @host_env = host_env
      @callback_path = callback_path
      @scopes = scopes
      @feature = feature
    end

    # @return [String] where the provider sends the browser back, e.g.
    #   https://ai.example.com/oauth/oidc/callback
    def redirect_uri
      "#{ENV.fetch('APP_PROTOCOL', 'http')}://#{host}#{callback_path}"
    end

    # @return [String, nil] the client id the instance's secrets assign, e.g. GRAFANA_OAUTH_CLIENT_ID
    def uid
      ENV.fetch(uid_env, nil)
    end

    # @return [Doorkeeper::Application, nil] nil until dc:oauth:clients:upsert registered the client
    def application
      Doorkeeper::Application.find_by(uid:) if uid.present?
    end

    # @return [Array<String>] the environment variables this client still needs, in the order an
    #   operator would set them; empty once it can be registered
    def missing_environment
      { host_env => host, uid_env => uid, secret_env => secret }.select { |_, value| value.blank? }.keys
    end

    # A client of a disabled feature stays in .list all the same: an application registered while the
    # feature was enabled is then still gated by its permission, which the feature withdraws as well.
    #
    # @return [Boolean] whether the instance runs this service at all
    def enabled?
      @feature.nil? || @feature.enabled?
    end

    # @return [Boolean] whether the environment names everything the client is registered with
    def configured?
      missing_environment.empty?
    end

    # Writes name, secret and trust on every run, so an application renamed or no longer marked trusted
    # under /oauth/applications gets both back, and a secret rotated in the instance's secrets converges
    # without anyone touching it. The consent dialog takes trust only from a confidential application.
    #
    # @return [Doorkeeper::Application]
    def upsert!
      Doorkeeper::Application
        .find_or_initialize_by(uid: uid)
        .tap { |application| application.update!(name: name, redirect_uri: redirect_uri, scopes: scopes, secret: secret, confidential: true, trusted: true) }
    end

    private

    def uid_env
      "#{env_prefix}_CLIENT_ID"
    end

    def secret_env
      "#{env_prefix}_CLIENT_SECRET"
    end

    def secret
      ENV.fetch(secret_env, nil)
    end

    def host
      ENV.fetch(host_env, nil)
    end
  end
end
