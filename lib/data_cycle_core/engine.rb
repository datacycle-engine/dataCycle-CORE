# frozen_string_literal: true

module DataCycleCore
  class Engine < ::Rails::Engine
    isolate_namespace DataCycleCore

    config.action_dispatch.cookies_serializer = :json
    config.action_controller.per_form_csrf_tokens = true
    config.action_controller.forgery_protection_origin_check = true
    # Configure SSL options to enable HSTS with subdomains. Previous versions had false.
    config.ssl_options = { hsts: { subdomains: true } }
    # Enable parameter wrapping for JSON. You can disable this by setting :format to an empty array.
    ActiveSupport.on_load(:action_controller) do
      wrap_parameters format: [:json]
    end

    # use active_record as orm (!not mongoid)
    config.app_generators.orm = :active_record
    config.active_record.schema_format = :sql
    config.active_record.dump_schemas = :all
    config.active_record.default_timezone = :utc # Or :local

    # backend for active_job
    config.active_job.queue_adapter = :solid_queue
    config.solid_queue.preserve_finished_jobs = false
    # How long a concurrency lock survives without being refreshed. The dispatcher deletes every
    # semaphore past it and then releases a blocked duplicate, so the value has to outlast the
    # longest stretch in which nothing refreshes the lock.
    #
    # The gem's 3 minutes does not: a job holds its lock from dispatch, but the refresh timer in
    # +with_extended_concurrency_lock+ only starts once the job runs, so a job left waiting for a
    # free worker loses its lock and a duplicate becomes runnable beside it — the trade-off
    # +ImportJob+ documents at its own +duration:+. At 10 minutes, which is also the dispatcher's
    # default +concurrency_maintenance_interval+, the sweep additionally stops finding keys that a
    # content save is still acquiring inside its transaction, which is what the two deadlocked over.
    config.solid_queue.default_concurrency_control_period = 10.minutes
    # Budget the supervisor spends waiting for its workers before SIGQUITing them. Jobs that are
    # still running when it expires are released back to the queue by the supervisor's own
    # deregistration (SolidQueue::Process#deregister cascades to its supervisees), so they resume
    # after the restart instead of failing — but only if the supervisor itself is not killed first.
    # Keep this well below the smallest container stop_grace_period in play, and see
    # DataCycleCore::JobRecovery for the safety net when it is killed anyway.
    #
    # The ceiling is the local jobs container, which sets no stop_grace_period and so gets docker's
    # 10s default (production sets a longer one); 5s leaves that ample room for the SIGQUIT and the
    # deregistering DELETE. That happens to be the gem default too, and is pinned here so a gem
    # update cannot move it without the grace periods above being re-checked. Anything shorter buys
    # nothing and costs: every deploy would kill the short jobs — mails, cache invalidation,
    # webhooks — that would have finished on their own, and a released mailer job re-runs its
    # delivery from the top. It cannot save a long import either way, so there is no point tuning
    # for one.
    config.solid_queue.shutdown_timeout = 5.seconds

    # set default language and no errors for non standard languages
    config.i18n.enforce_available_locales = false
    config.i18n.default_locale = :de
    # off by default, host projects enable it per environment; translated content is unaffected
    # as long as Mobility's fallbacks plugin stays off (see config/initializers/mobility.rb)
    config.i18n.fallbacks = false
    config.action_view.form_with_generates_remote_forms = true

    # disable Query logger in development environment
    config.active_record.logger = nil if Rails.env.development? && ENV['RAILS_LOG_TO_STDOUT'].blank?

    # prevent span tags inside HTML-Attributes for missing translations
    config.action_view.debug_missing_translation = false

    # active storage default options
    config.active_storage.resolve_model_to_route = :rails_storage_proxy

    # disable messages in log file for unpermitted parameters
    config.action_controller.action_on_unpermitted_parameters = false

    # disable parameter wrapping
    config.action_controller.wrap_parameters_by_default = false

    # configure executor for asnyc queries
    config.active_record.async_query_executor = :global_thread_pool
    config.active_record.global_executor_concurrency = ENV['PUMA_MAX_THREADS']&.to_i || 5

    # register the engine deprecator so the host application configures its behaviour centrally
    initializer 'data_cycle_core.deprecator' do |app|
      app.deprecators[:data_cycle_core] = DataCycleCore.deprecator
    end

    # append engine migration path -> no installation of migrations required
    initializer :append_migrations do |app|
      unless app.root.to_s.match?(root.to_s)
        config.paths['db/migrate'].expanded.each do |expanded_path|
          app.config.paths['db/migrate'] << expanded_path
        end
      end
    end

    # Active Record's pending check reads ActiveRecord::Migrator.migrations_paths, not the app's db/migrate
    # paths that every dataCycle gem's append_migrations extends, and db:load_config copies them over in db:*
    # tasks only: check_all_pending! in dc:oauth:clients:upsert would see the app's db/migrate alone.
    # after_initialize runs once every gem has appended its paths.
    config.after_initialize do |app|
      ActiveRecord::Migrator.migrations_paths = app.config.paths['db/migrate'].to_a
    end

    # include rake_tasks
    rake_tasks do
      Doorkeeper::Rake.load_tasks
    end

    config.autoload_once_paths << "#{root}/app/middlewares"

    config.before_initialize do |app|
      # resolve *_FILE=/run/secrets/* env vars into their plain counterparts
      # mirrors the behaviour of init/resolve-secrets.sh for docker exec / rake invocations
      ENV.select { |k, v| k.end_with?('_FILE') && v.start_with?('/run/secrets/') }.each do |file_var, path|
        var = file_var.delete_suffix('_FILE')
        next if ENV.key?(var) && !ENV[var].empty?
        raise "Secret file #{path} for environment variable '#{var}' does not exist or is not a regular file" unless File.file?(path)

        ENV[var] = File.read(path).strip
      end

      app.config.load_defaults 8.1
      # Rails 8.1 defaults YJIT to production only. Keep it on everywhere: the gem is developed
      # and tested against the same JIT behaviour it runs under in production. This has to sit on
      # the application config - Rails::Engine::Configuration#yjit= never reaches the
      # :enable_yjit initializer, which reads Rails.application.config.yjit.
      app.config.yjit = true
      app.config.active_record.belongs_to_required_by_default = false
      ###
      app.config.time_zone = 'Europe/Vienna'
      app.config.exceptions_app = routes
      app.middleware.insert 0, DataCycleCore::RejectEncodedPathTraversalMiddleware
      app.middleware.insert 0, DataCycleCore::Utf8CleanerMiddleware
      app.middleware.insert_before Rack::MethodOverride, DataCycleCore::RejectMalformedMultipartMiddleware
    end

    config.to_prepare do
      Rails.autoloaders.main.ignore(
        [
          Rails.root.join('app', 'extensions'),
          Rails.root.join('app', 'decorators')
        ]
      )
      Dir.glob(
        [
          Rails.root.join('app', 'decorators', '**', '*_decorator*.rb'),
          Rails.root.join('app', 'extensions', '**', '*.rb')
        ]
      ).each do |c|
        load c
      end

      ActionMailer::Base.layout -> { @resource.try(:mailer_layout)&.then { |l| l.starts_with?('data_cycle_core/') ? l : "data_cycle_core/#{l}" } || 'data_cycle_core/mailer' }
      ActionMailer::Base.default from: ->(_) { @resource.try(:mailer_from) || Rails.configuration.action_mailer.default_options[:from] }
      ActionMailer::Base.helper 'data_cycle_core/email'
      ActiveSupport.on_load :action_mailer do
        include DataCycleCore::EmailHelper
      end

      Devise::SessionsController.layout 'data_cycle_core/devise'
      Devise::RegistrationsController.layout 'data_cycle_core/devise'
      Devise::ConfirmationsController.layout 'data_cycle_core/devise'
      Devise::UnlocksController.layout 'data_cycle_core/devise'
      Devise::PasswordsController.layout 'data_cycle_core/devise'
    end
  end
end
