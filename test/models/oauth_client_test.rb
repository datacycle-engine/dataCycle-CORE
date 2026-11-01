# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # The registry behind the upsert task and the grant gate (config/initializers/doorkeeper.rb).
  class OauthClientTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include DataCycleCore::AiCockpitTestHelper

    GRAFANA_ENV = {
      'APP_PROTOCOL' => 'https',
      'APP_HOST' => 'dc.example.com',
      'GRAFANA_OAUTH_CLIENT_ID' => 'grafana-uid',
      'GRAFANA_OAUTH_CLIENT_SECRET' => 'grafana-secret'
    }.freeze

    OPENWEBUI_ENV = {
      'APP_PROTOCOL' => 'https',
      'APP_HOST' => 'dc.example.com',
      'OPENWEBUI_HOST' => 'ai.example.com',
      'OPENWEBUI_OAUTH_CLIENT_ID' => 'openwebui-uid',
      'OPENWEBUI_OAUTH_CLIENT_SECRET' => 'openwebui-secret'
    }.freeze

    # Before the registry the gate read `next true unless client.name == 'Grafana'`, so a second
    # client was released to every signed in user. A client without a permission would do that again.
    test 'every registered client names the permission that gates its grant' do
      DataCycleCore::OauthClient.list.each do |client|
        assert_predicate client.permission, :present?, "#{client.name} is registered without a permission"
      end
    end

    test 'an application registered by hand is not in the registry, even under the name Grafana' do
      with_env(GRAFANA_ENV) do
        assert_nil DataCycleCore::OauthClient.for_application(Doorkeeper::Application.new(name: 'Grafana', uid: 'customer-uid'))
      end
    end

    test 'a client whose environment is incomplete is skipped and names what it misses' do
      with_env(GRAFANA_ENV.transform_values { nil }) do
        client = oauth_client('Grafana')

        assert_not_predicate client, :configured?
        assert_equal ['APP_HOST', 'GRAFANA_OAUTH_CLIENT_ID', 'GRAFANA_OAUTH_CLIENT_SECRET'],
                     client.missing_environment
      end
    end

    test 'the redirect uri is built from the host the service runs on' do
      with_env(GRAFANA_ENV) do
        client = oauth_client('Grafana')

        assert_predicate client, :configured?
        assert_equal 'https://dc.example.com/grafana/login/generic_oauth', client.redirect_uri
      end
    end

    # OPENWEBUI_HOST is the only one of the three that datacycle-docker cannot generate.
    test 'the chat interface is not registered without a host of its own' do
      with_env(OPENWEBUI_ENV.merge('OPENWEBUI_HOST' => nil)) do
        client = oauth_client('Open WebUI')

        assert_not_predicate client, :configured?
        assert_equal ['OPENWEBUI_HOST'], client.missing_environment
      end
    end

    test 'the task registers the chat interface only while the ai_cockpit feature is enabled' do
      with_env(OPENWEBUI_ENV) do
        DataCycleCore::Feature::AiCockpit.stub(:enabled?, false) do
          capture_io { DataCycleCore::RakeTaskService.invoke('dc:oauth:clients:upsert') }
        end

        assert_not Doorkeeper::Application.exists?(uid: 'openwebui-uid')

        capture_io { DataCycleCore::RakeTaskService.invoke('dc:oauth:clients:upsert') }

        assert Doorkeeper::Application.exists?(uid: 'openwebui-uid')
      end
    ensure
      Doorkeeper::Application.where(uid: 'openwebui-uid').destroy_all
    end

    # The feature withdraws openwebui_chat as well, so an application registered while it was enabled
    # admits nobody rather than falling back to the gate of an application registered by hand.
    test 'the chat interface admits nobody once the ai_cockpit feature is disabled' do
      tester = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
      grant_ai_cockpit(tester)

      with_env(OPENWEBUI_ENV) do
        application = oauth_client('Open WebUI').upsert!

        assert DataCycleCore::OauthClient.authorized?(application, tester)

        DataCycleCore::Feature::AiCockpit.stub(:enabled?, false) do
          assert_not DataCycleCore::OauthClient.authorized?(application, tester)
        end
      end
    ensure
      Doorkeeper::Application.where(uid: 'openwebui-uid').destroy_all
    end

    test 'the chat interface is reached on its own host rather than below APP_HOST' do
      with_env(OPENWEBUI_ENV) do
        client = oauth_client('Open WebUI')

        assert_predicate client, :configured?
        assert_equal 'https://ai.example.com/oauth/oidc/callback', client.redirect_uri
      end
    end

    # An application's scopes bound what its client may request, and Open WebUI's login token is
    # also the credential it forwards to the MCP mounts, which take no token without that scope.
    test 'only the chat interface is registered with the mcp scope' do
      with_env(OPENWEBUI_ENV.merge(GRAFANA_ENV)) do
        scopes = ['Open WebUI', 'Grafana'].index_with { |name| oauth_client(name).upsert!.scopes }

        assert scopes['Open WebUI'].exists?(DataCycleCore::OauthAccessTokenStrategy::SCOPE)
        assert_not scopes['Grafana'].exists?(DataCycleCore::OauthAccessTokenStrategy::SCOPE)
      end
    ensure
      Doorkeeper::Application.where(name: ['Open WebUI', 'Grafana']).destroy_all
    end

    # The task runs on every container start, and a failing run aborts it: an application renamed under
    # /oauth/applications must not make the next run raise on the uid's uniqueness validation, and a
    # secret rotated in the instance's secrets has to reach the application.
    test 'a second upsert restores a renamed application in place and converges a rotated secret' do
      with_env(GRAFANA_ENV) do
        client = oauth_client('Grafana')
        client.upsert!.update!(name: 'Renamed Grafana')

        with_env('GRAFANA_OAUTH_CLIENT_SECRET' => 'rotated-secret') do
          client.upsert!
        end

        application = Doorkeeper::Application.find_by!(uid: 'grafana-uid')

        assert_equal ['Grafana', 'rotated-secret'], [application.name, application.secret]
      end
    ensure
      Doorkeeper::Application.where(uid: 'grafana-uid').destroy_all
    end

    # The consent dialog takes trust only from a confidential application, and /oauth/applications can
    # untick either flag.
    test 'a second upsert marks an application trusted and confidential again' do
      with_env(GRAFANA_ENV) do
        client = oauth_client('Grafana')
        client.upsert!.update!(trusted: false, confidential: false)

        application = client.upsert!

        assert_equal [true, true], [application.trusted?, application.confidential?]
      end
    ensure
      Doorkeeper::Application.where(uid: 'grafana-uid').destroy_all
    end

    test 'the task writes no client while migrations are pending' do
      with_env(GRAFANA_ENV) do
        ActiveRecord::Migration.stub(:check_all_pending!, -> { raise ActiveRecord::PendingMigrationError }) do
          capture_io { DataCycleCore::RakeTaskService.invoke('dc:oauth:clients:upsert') }
        end

        assert_not Doorkeeper::Application.exists?(uid: 'grafana-uid')
      end
    ensure
      Doorkeeper::Application.where(uid: 'grafana-uid').destroy_all
    end

    test 'the task name an older datacycle-docker calls still upserts the clients' do
      DataCycleCore::RakeTaskService.load_tasks
      # RakeTaskService.invoke reenables the task it is given, not that task's prerequisites
      Rake::Task['dc:oauth:clients:upsert'].reenable

      with_env(GRAFANA_ENV) do
        capture_io { DataCycleCore::RakeTaskService.invoke('dc:oauth:clients:upsert_grafana') }

        assert Doorkeeper::Application.exists?(uid: 'grafana-uid')
      end
    ensure
      Doorkeeper::Application.where(uid: 'grafana-uid').destroy_all
    end

    private

    def oauth_client(name)
      DataCycleCore::OauthClient.named(name)
    end

    def with_env(values)
      previous = values.keys.index_with { |key| ENV.fetch(key, nil) }
      values.each { |key, value| ENV[key] = value }
      yield
    ensure
      previous.each { |key, value| ENV[key] = value }
    end
  end
end
