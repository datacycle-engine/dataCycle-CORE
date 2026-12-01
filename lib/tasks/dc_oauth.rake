# frozen_string_literal: true

namespace :dc do
  namespace :oauth do
    namespace :clients do
      # datacycle-docker runs this on every web start, and a failure aborts the start. Development starts web
      # before db:migrate, so the upsert would write a column not added yet ("unknown attribute 'trusted'").
      desc 'create or update the OAuth client applications dataCycle provisions for its own services and the KI-Plattform'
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

        ki_plattform = DataCycleCore::KiPlattformOauthClient
        if ki_plattform.missing_environment.any?
          puts "#{ki_plattform::NAME}: #{ki_plattform.missing_environment.join(', ')} not set, skipping"
        else
          ki_plattform.upsert!
          puts "#{ki_plattform::NAME}: registered for #{ki_plattform::REDIRECT_URI}"
        end
      end

      # datacycle-docker's pre-run script called this name until datacycle-docker!9, and an unknown task
      # aborts the web container's start. It can go once every project runs that change.
      desc 'deprecated name of dc:oauth:clients:upsert'
      task upsert_grafana: :upsert

      # Data migration 20260930085742 calls it, and upsert above covers it on every start since.
      desc 'create or update the KI-Plattform OAuth client application'
      task upsert_ki_plattform: :environment do
        missing = DataCycleCore::KiPlattformOauthClient.missing_environment
        abort("Missing #{missing.map { |key| "\"#{key}\"" }.join(', ')}!") if missing.any?

        DataCycleCore::KiPlattformOauthClient.upsert!
      end
    end
  end
end
