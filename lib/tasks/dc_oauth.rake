# frozen_string_literal: true

namespace :dc do
  namespace :oauth do
    namespace :clients do
      # datacycle-docker runs this on every web start, and a failure aborts the start. Development starts web
      # before db:migrate, so the upsert would write a column not added yet ("unknown attribute 'trusted'").
      desc 'create or update the OAuth client applications dataCycle provisions for its own services'
      task upsert: :environment do
        begin
          ActiveRecord::Migration.check_all_pending!
        rescue ActiveRecord::PendingMigrationError
          puts 'Pending migrations, skipping until the first run after db:migrate'
          next
        end

        DataCycleCore::OauthClient.list.select(&:enabled?).each do |client|
          unless client.configured?
            puts "#{client.name}: #{client.missing_environment.join(', ')} not set, skipping"
            next
          end

          client.upsert!
          puts "#{client.name}: registered for #{client.redirect_uri}"
        end
      end

      # datacycle-docker's pre-run script called this name until datacycle-docker!9, and an unknown task
      # aborts the web container's start. It can go once every project runs that change.
      desc 'deprecated name of dc:oauth:clients:upsert'
      task upsert_grafana: :upsert

      desc 'create or update the KI-Plattform OAuth client application'
      task upsert_ki_plattform: :environment do
        abort('Missing "KI_PLATTFORM_OAUTH_CLIENT_ID"!') if ENV['KI_PLATTFORM_OAUTH_CLIENT_ID'].blank?
        abort('Missing "KI_PLATTFORM_OAUTH_CLIENT_SECRET"!') if ENV['KI_PLATTFORM_OAUTH_CLIENT_SECRET'].blank?

        # redirect_uri and scopes mirror CustomerInstance in data-cycle-ki-plattform
        Doorkeeper::Application.find_or_initialize_by(uid: ENV['KI_PLATTFORM_OAUTH_CLIENT_ID']).update!(
          name: 'KI-Plattform',
          redirect_uri: 'https://ai-platform.datacycle.cloud/sso/callback',
          scopes: 'openid email profile roles groups',
          secret: ENV['KI_PLATTFORM_OAUTH_CLIENT_SECRET'],
          confidential: true,
          trusted: true
        )
      end
    end
  end
end
