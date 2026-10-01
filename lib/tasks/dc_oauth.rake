# frozen_string_literal: true

namespace :dc do
  namespace :oauth do
    namespace :clients do
      desc 'create or update the Grafana OAuth client application'
      task upsert_grafana: :environment do
        abort('Missing "GRAFANA_OAUTH_CLIENT_ID"!') if ENV['GRAFANA_OAUTH_CLIENT_ID'].blank?
        abort('Missing "GRAFANA_OAUTH_CLIENT_SECRET"!') if ENV['GRAFANA_OAUTH_CLIENT_SECRET'].blank?

        grafana_app = Doorkeeper::Application.find_by(name: 'Grafana')
        if grafana_app
          grafana_app.update!(
            redirect_uri: "#{ENV.fetch('APP_PROTOCOL', 'http')}://#{ENV.fetch('APP_HOST', 'localhost:3003')}/grafana/login/generic_oauth",
            scopes: 'openid profile email roles',
            uid: ENV['GRAFANA_OAUTH_CLIENT_ID'],
            secret: ENV['GRAFANA_OAUTH_CLIENT_SECRET']
          )
        else
          Doorkeeper::Application.create!(
            name: 'Grafana',
            redirect_uri: "#{ENV.fetch('APP_PROTOCOL', 'http')}://#{ENV.fetch('APP_HOST', 'localhost:3003')}/grafana/login/generic_oauth",
            scopes: 'openid profile email roles',
            uid: ENV['GRAFANA_OAUTH_CLIENT_ID'],
            secret: ENV['GRAFANA_OAUTH_CLIENT_SECRET']
          )
        end
      end

      desc 'create or update the KI-Plattform OAuth client application'
      task upsert_ki_plattform: :environment do
        abort('Missing "KI_PLATTFORM_OAUTH_CLIENT_ID"!') if ENV['KI_PLATTFORM_OAUTH_CLIENT_ID'].blank?
        abort('Missing "KI_PLATTFORM_OAUTH_CLIENT_SECRET"!') if ENV['KI_PLATTFORM_OAUTH_CLIENT_SECRET'].blank?

        # redirect_uri and scopes mirror CustomerInstance in data-cycle-ki-plattform
        Doorkeeper::Application.find_or_initialize_by(uid: ENV['KI_PLATTFORM_OAUTH_CLIENT_ID']).update!(
          name: 'KI-Plattform',
          redirect_uri: 'https://ai-platform.datacycle.cloud/sso/callback',
          scopes: 'openid email profile roles groups',
          secret: ENV['KI_PLATTFORM_OAUTH_CLIENT_SECRET']
        )
      end
    end
  end
end
