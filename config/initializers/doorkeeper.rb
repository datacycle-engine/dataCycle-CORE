# frozen_string_literal: true

# An initializer can autoload neither Feature::AiCockpit nor the token strategies, so this reads the
# feature's switch from the configuration, and mcp and ai_cockpit below are the SCOPEs of
# OauthAccessTokenStrategy and AiCockpitAccessTokenStrategy written out.
ai_cockpit = DataCycleCore.features.dig(:ai_cockpit, :enabled)

Doorkeeper.configure do
  orm :active_record

  base_controller 'DataCycleCore::ApplicationController'
  default_scopes :public
  optional_scopes :openid, :profile, :email, :roles, :groups, *([:mcp, :ai_cockpit] if ai_cockpit)

  # Open WebUI forwards the token on every tool call and refreshes it shortly before it expires.
  # Without a refresh token it deletes its session instead, and the chat loses its tools. The
  # KI-Plattform's central instance keeps an ai_cockpit token for its portal, and renews it once it
  # has expired.
  use_refresh_token do |context|
    [DataCycleCore::OauthAccessTokenStrategy, DataCycleCore::AiCockpitAccessTokenStrategy].any? { |strategy| strategy.credential?(context.client, context.scopes) }
  end

  # A signed-out user is redirected from here, not thrown to warden's failure app: that would store the request
  # with prompt=login still in it, which asks for a second sign-in after the first. The redirect also lets
  # doorkeeper-openid_connect answer prompt=none with login_required.
  resource_owner_authenticator do
    if current_user.nil?
      store_location_for(:user, return_without_oidc_prompt_param('login')) if request.get?
      redirect_to new_user_session_path, alert: I18n.t('devise.failure.unauthenticated')
      next
    end

    authorize!(:authenticate_with, :oauth)
    current_user
  end

  # doorkeeper-openid_connect validates a signed-out user's request too, after the authenticator above has sent
  # them to the sign-in, and answers prompt=none with login_required only if the request is valid. That request
  # issues no grant, so the gate passes it and decides once the user has signed in.
  authorize_resource_owner_for_client do |application, resource_owner|
    next true if resource_owner.nil?

    DataCycleCore::OauthClient.authorized?(application, resource_owner)
  end

  admin_authenticator do |_routes|
    current_user ||= warden.authenticate!(scope: :user)
    authorize!(:manage, Doorkeeper::Application) if current_user
    current_user
  end

  grant_flows ['authorization_code', 'implicit_oidc']

  # An application marked trusted under /oauth/applications skips the consent dialog, unless it is a
  # public client: its identity cannot be proven, so a request in its name may come from any app
  # (RFC 8252 8.6). The upsert tasks mark dataCycle's own services, whose users the grant gate above has
  # already chosen: a dialog would ask each of them once for an application they cannot pick anyway.
  skip_authorization do |_resource_owner, client|
    client.application.trusted? && client.application.confidential?
  end

  # a loopback callback (http://localhost:3000/callback) never leaves the device, so RFC 8252 8.3 accepts it without TLS
  force_ssl_in_redirect_uri do |uri|
    next false if Rails.env.development?

    uri.host != 'localhost' && !Doorkeeper::OAuth::Helpers::URIChecker.loopback_uri?(uri)
  end
end

Doorkeeper::OpenidConnect.configure do
  # OIDC Discovery 1.0 4.3: the discovery issuer and every ID token's iss must be this same URL, and ID tokens are built without a request to take a host from
  issuer { Rails.application.config.action_mailer.default_url_options.slice(:protocol, :host).values.join('://') }

  # The endpoints the discovery document lists take the issuer's protocol. With the gem's default, http outside production, Open WebUI on an https
  # development instance (datacycle-docker's netbird overlay) would post its token request to port 80, where traefik answers with a 308 that Open WebUI does not follow.
  protocol { Rails.application.config.action_mailer.default_url_options[:protocol] }

  signing_key(
    if (path = ENV['OPENID_CONNECT_PRIVATE_KEY_PEM_FILE']).present? && File.exist?(path)
      File.read(path)
    else
      ENV['OPENID_CONNECT_PRIVATE_KEY_PEM']
    end
  )

  subject_types_supported [:public]

  # Open WebUI caps a token's expiry at its ID token's exp and refreshes five minutes ahead, so the
  # gem's 120 seconds would have it refresh on every tool call.
  expiration Doorkeeper.config.access_token_expires_in if ai_cockpit

  resource_owner_from_access_token do |access_token|
    DataCycleCore::User.find_by(id: access_token.resource_owner_id)
  end

  # prompt=login, or a max_age the last sign-in exceeds: the user signs in again, under another account if
  # they like, and lands on return_to, the authorization request without prompt=login
  reauthenticate_resource_owner do |resource_owner, return_to|
    sign_out(resource_owner)
    store_location_for(:user, return_to)
    redirect_to new_user_session_path
  end

  # Depending on your configuration, a DoubleRenderError could be raised
  # if render/redirect_to is called at some point before this callback is executed.
  # To avoid the DoubleRenderError, you could add these two lines at the beginning
  #  of this callback: (Reference: https://github.com/rails/rails/issues/25106)
  #   self.response_body = nil
  #   @_response_body = nil
  select_account_for_resource_owner do |resource_owner, return_to|
    # Example implementation:
    # store_location_for resource_owner, return_to
    # redirect_to account_select_url
  end

  subject do |resource_owner, _application|
    resource_owner.id
  end

  auth_time_from_resource_owner(&:current_sign_in_at)

  claims do
    claim :email do |resource_owner, _scopes, _access_token|
      resource_owner.email
    end

    claim :email_verified do |resource_owner, _scopes, _access_token|
      resource_owner.respond_to?(:confirmed?) && resource_owner.confirmed?
    end

    claim :name, scope: :profile do |resource_owner, _scopes, _access_token|
      resource_owner.full_name
    end

    claim :roles, scope: :roles do |resource_owner, _scopes, _access_token|
      Array.wrap(resource_owner.role_name)
    end

    claim :groups, scope: :groups do |resource_owner, _scopes, _access_token|
      resource_owner.group_names
    end
  end
end
