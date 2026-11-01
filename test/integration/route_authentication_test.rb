# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Every route needs a login, except the ones PUBLIC_ROUTES names (#52503): those of config/routes.rb,
  # and those Rails and the gems draw next to the engine's mount, as Active Storage does its direct
  # uploads. A route counts as needing one when one of its constraints throws :warden for an anonymous
  # request, as `authenticate` and the token constraints of the MCP routes do.
  #
  # PUBLIC_ROUTES names a route by its name, by its controller#action (the path of a route without a
  # controller) or by its controller for all of that controller's routes. The roots and the /docs and
  # /static routes go by name, as `backend#index` and `static#show` would also cover `POST /` and
  # /guides, which need a login.
  class RouteAuthenticationTest < DataCycleCore::TestCases::ActiveSupportTestCase
    PUBLIC_ROUTES = [
      # Devise: sign in, password reset, confirmation, OmniAuth, and Feature::UserRegistration's sign up
      'data_cycle_core/sessions', 'data_cycle_core/passwords', 'data_cycle_core/confirmations',
      'data_cycle_core/omniauth', 'data_cycle_core/registrations',
      # Doorkeeper and OpenID Connect, whose controllers ask for the login or the token themselves
      'data_cycle_core/oauth/authorizations', 'data_cycle_core/oauth/tokens', 'data_cycle_core/oauth/applications',
      'data_cycle_core/oauth/authorized_applications', 'data_cycle_core/oauth/token_info',
      'data_cycle_core/oauth/userinfo', 'data_cycle_core/oauth/discovery',
      # the root: the backend once signed in, the redirect to the sign in before
      'authenticated_root', 'root',
      'data_cycle_core/exceptions',
      # /docs for customers and /static for imprint, privacy policy and terms - /guides needs a login
      'docs', 'docs_with', 'static_with',
      # files and thumbnails of assets, by uuid
      'data_cycle_core/missing_asset#show', 'data_cycle_core/missing_asset#processed', 'data_cycle_core/things#asset',
      # the info page some projects show publicly, UI translations, and the answer to an expired session
      'data_cycle_core/frontend#info', 'data_cycle_core/application#translate', 'data_cycle_core/application#reload_required',
      # asks for the sign in itself, since oewein's prepended show sends download links without one
      'data_cycle_core/data_links#show',
      # the list of importers the terms of service link to (#32014)
      'data_cycle_core/external_systems#index',
      # the OPTIONS request Microsoft Explorer sends before WebDAV
      'data_cycle_core/webdav/v1/contents#options',
      # Active Storage's files by signed id or key; its direct uploads are refused for everyone
      # (config/initializers/active_storage.rb)
      'active_storage/blobs/redirect', 'active_storage/blobs/proxy', 'active_storage/representations/redirect',
      'active_storage/representations/proxy', 'active_storage/disk', 'active_storage/direct_uploads',
      # Action Mailbox: the ingresses answer 404 unless one is configured, the conductor 403 outside development
      'action_mailbox/ingresses/postmark/inbound_emails', 'action_mailbox/ingresses/relay/inbound_emails',
      'action_mailbox/ingresses/sendgrid/inbound_emails', 'action_mailbox/ingresses/mandrill/inbound_emails',
      'action_mailbox/ingresses/mailgun/inbound_emails', 'rails/conductor/action_mailbox/inbound_emails',
      'rails/conductor/action_mailbox/inbound_emails/sources', 'rails/conductor/action_mailbox/reroutes',
      'rails/conductor/action_mailbox/incinerates',
      # Turbo's pages for native apps, which hold no data, and ActionCable, which refuses a connection
      # without a user (ApplicationCable::Connection)
      'turbo/native/navigation', '/cable'
    ].to_set.freeze

    test 'every route needs a login, except the ones named public' do
      unexpected = routes_without_login.reject { |route| public_route?(route) }.map { |route| describe_route(route) }

      assert_empty unexpected, 'answer without a login, but PUBLIC_ROUTES does not name them'
    end

    test 'the sign in answers without a login' do
      assert_includes routes_without_login.map { |route| route_key(route) }, 'data_cycle_core/sessions#new'
    end

    private

    def routes_without_login
      @routes_without_login ||= app_routes.reject { |route| needs_login?(route) }
    end

    # The engine's routes and the app's around them. The app's mount of the engine is left out, as it
    # answers with the engine's routes.
    def app_routes
      DataCycleCore::Engine.routes.routes.to_a +
        Rails.application.routes.routes.reject { |route| route.app.rack_app == DataCycleCore::Engine }
    end

    def needs_login?(route)
      app = route.app

      while app.is_a?(ActionDispatch::Routing::Mapper::Constraints)
        return true if app.constraints.any? { |constraint| throws_warden?(constraint) }

        app = app.app
      end

      false
    end

    def throws_warden?(constraint)
      return false unless constraint.respond_to?(:call)

      catch(:warden) do
        constraint.call(anonymous_request)
        return false
      end

      true
    end

    def anonymous_request
      env = Rack::MockRequest.env_for('/', Rails.application.env_config.merge('rack.session' => {}))
      # Warden::Manager.new(app, options) deletes :default_strategies from the options it is handed
      warden = Warden::Manager.new(nil) { |config| config.replace(Devise.warden_config) }
      env['warden'] = Warden::Proxy.new(env, warden)
      ActionDispatch::Request.new(env)
    end

    def public_route?(route)
      [route.name, route_key(route), route.defaults[:controller]].any? { |key| PUBLIC_ROUTES.include?(key) }
    end

    def route_key(route)
      return route.path.spec.to_s if route.defaults[:controller].nil?

      route.defaults.values_at(:controller, :action).join('#')
    end

    def describe_route(route)
      "#{route.verb.presence || 'ANY'} #{route.path.spec} -> #{route_key(route)}"
    end
  end
end
