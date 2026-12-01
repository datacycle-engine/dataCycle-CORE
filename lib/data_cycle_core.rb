# frozen_string_literal: true

# rails essentials
require 'rails'
require 'active_model/railtie'
require 'active_job/railtie'
require 'active_record/railtie'
require 'active_storage/engine'
require 'action_controller/railtie'
require 'action_mailer/railtie'
require 'action_view/railtie'
require 'action_cable/engine'
require 'ostruct' # OpenStruct is used across the gem and stops being a default gem with ruby 3.5
require 'turbo-rails'

# Databases
require 'pg'
require 'neighbor'
require 'activerecord-postgis-adapter'
require 'acts_as_tree'
require 'rgeo'
require 'rgeo-geojson'
require 'rgeo-shapefile'
require 'mongoid'

# event scheduling
require 'ice_cube'
# fix for ice_cube interfering with global i18n hash
require 'ice_cube/railtie'

# authentication
require 'devise'
require 'invisible_captcha'

# authorization
require 'cancancan'

# pagination
require 'kaminari'
# print formatting for e.g. hashes
# require 'awesome_print'
require 'amazing_print'
# request-throttling middleware
require 'rack/attack'
# validator for json data
require 'json-schema'
# backgound-jobs
require 'solid_queue'

# REST-client
require 'faraday'
require 'faraday/retry'
require 'faraday/follow_redirects'

# Breadcrumbs
require 'gretel'

# rendering json responses
require 'jbuilder'

# Model Context Protocol server (api/mcp)
require 'mcp'

require 'acts_as_paranoid'

require 'dry-transformer'
require 'dry-validation'

# redcarpet (for markdown rendering)
require 'redcarpet'

# progress bar
require 'ruby-progressbar'

require 'premailer'

require 'dotiw'

require 'dotenv/load'

# Frontend Asset Loader
require 'vite_rails'

# Translations
require 'mobility'

require 'holidays'

module DataCycleCore
  mattr_accessor :breadcrumb_root_name
  self.breadcrumb_root_name = 'Dashboard'

  # :special_data_attributes: @deprecated: remove after APIv2 migrations
  # special data attributes are ignored by the standard json serializes and must be handled by the application itself
  mattr_accessor :special_data_attributes
  self.special_data_attributes = ['id', 'validity_period']

  mattr_accessor :internal_data_attributes
  self.internal_data_attributes = ['date_created', 'date_modified', 'date_deleted', 'is_part_of']

  mattr_accessor :asset_objects
  self.asset_objects = [
    'DataCycleCore::Image',
    'DataCycleCore::Video',
    'DataCycleCore::Audio',
    'DataCycleCore::Pdf',
    'DataCycleCore::DataCycleFile',
    'DataCycleCore::TextFile',
    'DataCycleCore::SrtFile'
  ]

  mattr_accessor :allowed_api_strategies
  self.allowed_api_strategies = [
    'DataCycleCore::Generic::MediaArchive::Webhook',
    'DataCycleCore::Generic::Common::Webhook',
    'DataCycleCore::Generic::Common::LoggingWebhook',
    'DataCycleCore::Generic::FeratelIdentityServer::Webhook',
    'DataCycleCore::Generic::Sulu::Webhook',
    'DataCycleCore::Generic::ExternalLink::Webhook',
    'DataCycleCore::Generic::Amtangee::Webhook',
    'DataCycleCore::Generic::ExternalContentForm::Webhook',
    'DataCycleCore::Generic::DataCycleApiV4::Webhook'
  ]

  mattr_accessor :excluded_filter_classifications
  self.excluded_filter_classifications = [
    'Angebotszeitraum', 'Antwort', 'Datei', 'Frage', 'Veranstaltungstermin', 'Zeitleiste-Eintrag',
    'Öffnungszeit', 'Öffnungszeit - Zeitspanne', 'Öffnungszeit - Simple', 'Overlay',
    'Publikations-Plan', 'Textblock', 'EventSchedule', 'Skigebiet - Addon',
    'Event-Ticket-Angebot', 'Zimmer', 'Zutatengruppe', 'Zutat', 'Rezeptkomponente', 'Angebot', 'Inhaltsblock',
    'Zusatzangebot', 'Wetterprognose'
  ]

  mattr_accessor :ui_locales
  self.ui_locales = [:de, :en]

  mattr_accessor :notification_frequencies
  self.notification_frequencies = ['always', 'named_version', 'day', 'week']

  mattr_accessor :features
  self.features = {}

  # SECURITY (DC-01): host-app extensions to the remote_render allowlist
  # (see DataCycleCore::RemoteRenderGuard). Keep these tight — every entry widens an
  # authenticated "render this partial / call this helper" primitive.
  mattr_accessor :additional_remote_render_partials
  self.additional_remote_render_partials = []

  mattr_accessor :additional_remote_render_partial_prefixes
  self.additional_remote_render_partial_prefixes = []

  mattr_accessor :additional_remote_render_functions
  self.additional_remote_render_functions = []

  mattr_accessor :data_definition_mapping
  self.data_definition_mapping = {}

  mattr_accessor :experimental_features
  self.experimental_features = {}

  mattr_accessor :main_config
  self.main_config = {}

  mattr_accessor :new_dialog
  self.new_dialog = {}

  mattr_accessor :logo
  self.logo = {}

  mattr_accessor :global_configs
  self.global_configs = {}

  mattr_accessor :info_link
  self.info_link = nil
  # inheritable_attributes
  mattr_accessor :inheritable_attributes
  self.inheritable_attributes = ['validity_period']

  # number of preloaded embedded_objects and linked in show and edit views
  mattr_accessor :linked_objects_page_size
  self.linked_objects_page_size = 5

  mattr_accessor :max_asynch_classification_items
  self.max_asynch_classification_items = 50

  # webhooks
  mattr_accessor :webhooks
  self.webhooks = Array.wrap(ENV['WEBHOOKS']&.split(',')&.map(&:squish))

  # template directories
  mattr_accessor :template_path
  self.template_path = []
  mattr_accessor :default_template_paths
  self.default_template_paths = []

  # location of import/download configs
  mattr_accessor :external_sources_path
  self.external_sources_path = []

  # location of external_system configs
  mattr_accessor :external_systems_path
  self.external_systems_path = []

  # obsolete: remove after projects initializer update
  mattr_accessor :allowed_content_api_classifications
  self.allowed_content_api_classifications = []

  mattr_accessor :uploader_validations
  self.uploader_validations = {}

  mattr_accessor :default_map_position
  self.default_map_position = {}

  mattr_accessor :content_warnings
  self.content_warnings = {}

  mattr_accessor :oembed_providers
  self.oembed_providers = {}

  mattr_accessor :classification_visibilities
  self.classification_visibilities = ['show', 'api', 'tile', 'show_more', 'xml', 'compact', 'edit', 'list', 'filter', 'classification_overview', 'classification_administration', 'tree_view', 'content_classifier', 'annotation_pixie']

  mattr_accessor :classification_change_behaviour
  self.classification_change_behaviour = ['trigger_webhooks']

  mattr_accessor :cache_invalidation_depth
  self.cache_invalidation_depth = 3

  mattr_accessor :holidays_country_code
  self.holidays_country_code = :at

  mattr_accessor :persistent_activities
  self.persistent_activities = ['downloads']

  mattr_accessor :user_filters
  self.user_filters = []

  mattr_accessor :header_title
  self.header_title = -> { I18n.t("environment_name.#{Rails.env}", default: Rails.env) unless Rails.env.production? }

  mattr_accessor :data_link_bcc
  self.data_link_bcc = nil

  mattr_accessor :classification_icons
  self.classification_icons = {}

  mattr_accessor :external_system_template_paths
  self.external_system_template_paths = []

  mattr_accessor :permissions
  self.permissions = {}

  mattr_accessor :http_user_agent
  self.http_user_agent = "dataCycle/#{Gem.loaded_specs['data_cycle_core'].version} (#{ENV['COMPOSE_PROJECT_NAME'] || 'generic'})"

  # The queues core enqueues to. A name added here obliges every deployment's config/queue.yml to
  # serve it, and DataCycleCore::JobQueueValidation reports the ones it does not.
  mattr_accessor :job_queues
  self.job_queues = [
    :default,
    :importers,
    :importers_short,
    :cache_invalidation,
    :content_maintenance,
    :search_update,
    :mailers,
    :webhooks
  ]

  # queues that run external-system download/import jobs (see ExternalSystem#import_queue)
  mattr_accessor :importer_queues
  self.importer_queues = [:importers, :importers_short]

  # RSS in MB above which a SolidQueue worker ends itself after finishing a job, so the supervisor
  # replaces it with a freshly booted one (see +DataCycleCore::WorkerMemoryGuard+). It has to sit
  # above what a booted worker weighs, or every job recycles. 0 turns the guard off, and is what an
  # environment without JOBS_MAX_MEMORY gets; the containers set 2048 in datacycle-docker's
  # docker-compose-common.yaml.
  #
  # Read while +Bundler.require+ loads this file, so the value has to be in the process environment
  # the way compose passes it. dotenv-rails loads .env from a +before_configuration+ callback, which
  # config/application.rb reaches only when it subclasses +Rails::Application+, so a JOBS_MAX_MEMORY
  # put there reads as 0 and turns the guard off silently.
  mattr_accessor :worker_max_memory
  self.worker_max_memory = ENV['JOBS_MAX_MEMORY'].to_i

  # How many jobs this process runs at the same time, and therefore how many of them share its
  # single connection pool. One everywhere except inside a SolidQueue worker, where the hook in
  # +config/initializers/solid_queue.rb+ replaces it with that worker's configured thread count.
  #
  # Anything that opens a thread pool of its own per job has to divide the connection pool by this
  # before sizing itself, or the process runs out of connections as soon as more than one job is in
  # flight — see +DataCycleCore::WorkerPool.default_num_workers+.
  mattr_accessor :concurrent_job_threads
  self.concurrent_job_threads = 1

  mattr_accessor :schedule_occurrences_range
  self.schedule_occurrences_range = {
    start: -> { 1.year.ago },
    end: -> { 5.years.from_now }
  }

  mattr_accessor :cache_warmup
  self.cache_warmup = {}

  mattr_accessor :thing_attributes
  self.thing_attributes = ENV['THING_ATTRIBUTES'].to_s == 'true'

  mattr_accessor :schedule
  self.schedule = []

  mattr_accessor :cleanup_orphans
  self.cleanup_orphans = {}

  def self.setup
    yield self
  end

  # shared ActiveSupport deprecator for the engine; the class-level ActiveSupport::Deprecation.warn
  # is no longer available in Rails 8, so use this instance (e.g. DataCycleCore.deprecator.warn(...))
  def self.deprecator
    @deprecator ||= ActiveSupport::Deprecation.new('a future release', 'DataCycleCore')
  end

  # This will prevent the Rails Engine from generating all table prefixes with the engines name
  def self.table_name_prefix
  end

  def self.default_classification_visibilities
    classification_visibilities.except(['show_more', 'compact', 'tree_view', 'classification_overview'])
  end

  # Every repository dataCycle is assembled from, in lookup order: the host project first (so it
  # can override anything), then the vendored datacycle-* engines, then core. The regexp matches
  # the `datacycle-` prefix only, so core - vendored as `data-cycle-core` - is appended by name.
  #
  # Not memoized: railties are only complete once the application has booted.
  def self.root_paths
    [
      Rails.root,
      *Rails.application.railties
        .filter { |railtie| railtie.is_a?(::Rails::Engine) && railtie.root.to_s.match?(%r{vendor/gems/datacycle-}i) }
        .map(&:root)
        .reverse,
      DataCycleCore::Engine.root
    ].uniq
  end

  def self.configuration_paths
    root_paths.map { |path| path.join('config', 'configurations') }
  end

  def self.reset_configurations(file_name = '*')
    Dir.glob(configuration_paths.map { |p| File.join(p, file_name) }).map { |p| File.basename(p, '.*') }.uniq.each do |config_name|
      next unless respond_to?(config_name)

      send(:"#{config_name}=", {})
    end
  end

  def self.load_configurations_for_file(file_name)
    configuration_paths.each do |file_path|
      load_configurations(File.join(file_path, Rails.env, file_name, '**', '*.yml'))
      load_configurations(File.join(file_path, Rails.env, "#{file_name}.yml"))
      load_configurations(File.join(file_path, file_name, '**', '*.yml'), false)
      load_configurations(File.join(file_path, "#{file_name}.yml"))
    end
  end

  def self.load_configurations(path, include_environments = true)
    available_environments = ActiveRecord::Base.configurations.configurations.to_a.map(&:env_name).without('default').join('|')
    path_regex = include_environments ? %r{/configurations(?:/(?:#{available_environments}))?/(.*)} : %r{/configurations(?!/(?:#{available_environments}))/(.*)}

    Dir[path.to_s].index_with { |f|
      f.delete_suffix('.yml').match(path_regex)&.captures&.first&.split('/')
    }.compact.sort_by { |_k, v| -v.size }.each do |file_name, file_path|
      config_name = file_path.shift

      next unless respond_to?(config_name)

      new_value = YAML.safe_load(ERB.new(File.read(file_name)).result, permitted_classes: [Symbol], aliases: true)
      value = try(config_name)

      next unless new_value.present? || new_value.is_a?(FalseClass)

      if value.is_a?(::Hash) && new_value.is_a?(::Hash) # deep merge hashes
        new_value = file_path.reverse.inject(new_value) { |assigned_value, key| { key => assigned_value } }
        new_value = value.deep_merge(new_value) { |_k, v1, _v2| v1 }.with_indifferent_access
      elsif file_path.blank? && value.is_a?(::Array) && new_value.is_a?(::Array) # concatenate arrays only for top level
        new_value.concat(value)
      end

      send(:"#{config_name}=", new_value).freeze
    end
  end
end

require 'data_cycle_core/engine'
