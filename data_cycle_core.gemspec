# frozen_string_literal: true

$LOAD_PATH.push File.expand_path('lib', __dir__)

version = File.read(File.expand_path('./GEM_VERSION', __dir__)).strip

# Describe your gem and declare its dependencies:
Gem::Specification.new do |s|
  s.name        = 'data_cycle_core'
  s.version     = version
  s.authors     = ['dataCycle GmbH']
  s.email       = ['office@datacycle.at']
  s.homepage    = 'https://datacycle.info'
  s.summary     = 'dataCycle CORE - management system for linked data'
  s.license     = 'AGPLv3'

  s.files = Dir['{app,config,db,lib}/**/*', 'LICENSE', 'Rakefile', 'README.md', 'RELEASE_NOTES.md']

  s.required_ruby_version = '>= 3.3'

  # rails
  s.add_dependency 'connection_pool', '~> 2.5.5' # wait for fix: https://github.com/mperham/connection_pool/issues/210
  s.add_dependency 'rails', '~> 8.1.0'
  s.add_dependency 'turbo-rails'
  # Translations
  s.add_dependency 'mobility', '>= 1.3.1'
  # Frontend Asset Handling
  s.add_dependency 'vite_rails', '>= 3.0.19'
  s.add_dependency 'vite_ruby', '>= 3.9.2'
  # database
  s.add_dependency 'activerecord-postgis-adapter', '>= 11.1' # 11.1 is the first release for rails 8.1
  s.add_dependency 'acts_as_tree'
  s.add_dependency 'neighbor' # https://github.com/pgvector/pgvector-ruby For Rails, check out Neighbor
  s.add_dependency 'pg'
  s.add_dependency 'rgeo'
  s.add_dependency 'rgeo-geojson'
  s.add_dependency 'rgeo-proj4'
  s.add_dependency 'rgeo-shapefile'
  # mongoDB driver
  s.add_dependency 'mongoid', '~> 9.1.0'
  # REST Client
  s.add_dependency 'faraday'
  s.add_dependency 'faraday-follow_redirects'
  s.add_dependency 'faraday-retry'
  # XML Parser
  s.add_dependency 'nokogiri'
  # authentication
  s.add_dependency 'devise'
  s.add_dependency 'invisible_captcha'
  s.add_dependency 'jwt'
  # authorization
  s.add_dependency 'cancancan', '>= 3.3.0'
  # pagination
  s.add_dependency 'kaminari'
  # print formatting for e.g. hashes
  s.add_dependency 'amazing_print'
  # Benchmark.ms was removed from ActiveSupport in Rails 8.1 and lives in this gem again
  s.add_dependency 'benchmark', '>= 0.5'
  # OpenStruct is used throughout the gem and stops being a default gem with Ruby 3.5
  s.add_dependency 'ostruct'
  # ActiveSupport::JSON.decode passes its options to JSON.parse positionally, which json 3.0.0 made
  # keyword-only, so loading any JSON-typed attribute would raise ArgumentError (given 2, expected 1)
  s.add_dependency 'json', '< 3'
  # request-throttling middleware
  s.add_dependency 'rack-attack'
  # validator for json data
  s.add_dependency 'json-schema'

  # RDF schema generation (RDFS/OWL ontology + SHACL shapes) from the DataDefinitions (#50196).
  # The shapes are emitted triple by triple through Rdf::Terms.sh, so reading them back needs
  # the shacl gem but writing them does not — it sits in GemfileCore's :test group instead.
  s.add_dependency 'json-ld' # JSON-LD serialization + @context
  s.add_dependency 'rdf' # RDF graph model + N-Triples writer
  s.add_dependency 'rdf-rdfxml' # RDF/XML serialization
  s.add_dependency 'rdf-turtle' # Turtle serialization
  s.add_dependency 'rdf-vocab' # predefined vocabularies (schema.org, dct, skos, owl)
  # background-jobs
  s.add_dependency 'solid_queue'
  # Only still here for db/data_migrate/20260417160449_migrate_delayed_jobs_to_solid_queue.rb, which
  # needs Delayed::Job to move the leftover queue over. Drop it — together with the migration and the
  # delayed_jobs table — once every deployment has run that upgrade: Redmine #50816.
  s.add_dependency 'delayed_job_active_record'
  # Breadcrumbs
  s.add_dependency 'gretel'

  s.add_dependency 'jbuilder'

  s.add_dependency 'acts_as_paranoid'
  s.add_dependency 'dry-transformer', '>= 1.0'
  s.add_dependency 'dry-validation'
  s.add_dependency 'hashdiff', '>= 0.4.0'

  # gems for event-schedules
  s.add_dependency 'ice_cube'

  s.add_dependency 'mini_mime'

  # File Upload
  s.add_dependency 'exiftool_vendored', '>= 13.0'
  s.add_dependency 'image_processing', '~> 2.2', '>= 2.2.2'
  s.add_dependency 'mini_exiftool'
  s.add_dependency 'pdf-reader'
  s.add_dependency 'ruby-vips'
  s.add_dependency 'streamio-ffmpeg'

  # phash
  s.add_dependency 'phash-rb'

  s.add_dependency 'rails-html-sanitizer', '>= 1.0.4'
  # rufus scheduler
  s.add_dependency 'fugit' # also used to render cron schedules in admin dashboard
  s.add_dependency 'rufus-scheduler'

  # redis
  s.add_dependency 'hiredis'
  s.add_dependency 'redis', '< 5'

  # redcarpet (for rendering markdown)
  s.add_dependency 'redcarpet'

  # progress bar
  s.add_dependency 'ruby-progressbar'

  # URI (https://tools.ietf.org/html/rfc3986) and IRI (https://tools.ietf.org/html/rfc3987) Parser
  s.add_dependency 'addressable'

  s.add_dependency 'puma'
  s.add_dependency 'puma-status'
  s.add_dependency 'puma_worker_killer'

  # premailer
  s.add_dependency 'premailer'

  # Better distance_of_time_in_words (https://github.com/radar/distance_of_time_in_words)
  s.add_dependency 'dotiw'

  s.add_dependency 'holidays'

  s.add_dependency 'zip_tricks'

  # read CSV and XLSX Files
  s.add_dependency 'roo'

  # render PDFs
  s.add_dependency 'pdfkit'
  s.add_dependency 'wkhtmltopdf-binary'

  # ruby 3.2
  s.add_dependency 'net-ftp'
  s.add_dependency 'net-imap'
  s.add_dependency 'net-pop'
  s.add_dependency 'net-smtp'

  s.add_dependency 'jsonpath'
  s.add_dependency 'rexml' # used for Hash.from_xml

  s.add_dependency 'fastimage'

  # official Model Context Protocol SDK, used for the api/mcp server
  s.add_dependency 'mcp', '~> 1.5'

  s.post_install_message = 'run `bundle update & rails dc:upgrade` after updating this gem.'
  s.metadata['rubygems_mfa_required'] = 'true'
end
