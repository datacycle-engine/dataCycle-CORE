# frozen_string_literal: true

module DataCycleCore
  module TestPreparations
    require_relative 'disable_turbo_debouncer'
    require_relative 'disable_turbo_throttler'

    CONTENT_TABLES = [:creative_works, :events, :intangibles, :media_objects, :organizations, :persons, :places, :products, :things, :users].freeze
    ASSETS_PATH = Rails.root.join('..', 'fixtures', 'files').freeze
    # Fixture directories the dummy-data hash is populated from on first access (see dummy_data_hash).
    DUMMY_DATA_PATHS = [
      Rails.root.join('..', 'fixtures', 'data'),
      Rails.root.join('..', 'v4', 'fixtures', 'data')
    ].freeze
    EXCEPTED_ATTRIBUTES =
      {
        common: ['id', 'data_pool', 'data_type', 'publication_schedule', 'date_created', 'date_modified', 'date_deleted', 'release_status_id',
                 'release_status_comment', 'subject_of', 'is_linked_to', 'linked_thing', 'externalIdentifier', 'license_classification',
                 'universal_classifications', 'slug', 'schema_types', 'linked_in_text', 'linked_to_text', 'reusable', 'dummy', 'external_key',
                 'auto_geocoding'],
        creative_work: ['image', 'quotation', 'content_location', 'tags', 'textblock', 'output_channel', 'author', 'about', 'keywords', 'topic',
                        'video', 'potential_action', 'slug', 'work_translation', 'translation_of_work'],
        event: ['event_category', 'event_tag', 'v_ticket_categories', 'v_ticket_tags', 'feratel_owners', 'feratel_locations', 'feratel_status', 'slug',
                'hrs_dd_categories', 'feratel_facilities', 'schedule', 'puglia_ticket_type', 'marche_classifications', 'puglia_category', 'puglia_type',
                'piemonte_tag', 'piemonte_scope', 'piemonte_category', 'piemonte_coverage', 'piemonte_data_source', 'open_destination_one_keywords'],
        organization: ['slug'],
        place: ['stars', 'source', 'regions', 'google_tags', 'xamoom_tags', 'feratel_types', 'feratel_locations',
                'fontend_type', 'feratel_owners', 'feratel_topics', 'holiday_themes', 'poi_categories', 'tour_categories',
                'outdoor_active_tags', 'feratel_classifications', 'accommodation_categories', 'frontend_type', 'logo', 'country_code',
                'google_business_primary_category', 'google_business_additional_categories', 'feratel_status', 'topic',
                'feratel_content_score', 'content_score', 'feratel_facilities', 'piemonte_venue_category', 'wikidata_classification',
                'feratel_creative_commons', 'additional_information', 'slug'],
        person: ['slug'],
        products: ['slug']
      }.freeze

    # The dummy-data fixtures are an in-memory, per-process cache (raw JSON used as source
    # hashes for create_content) — they never hit the database, so unlike prepare_database!
    # they can't be loaded once in the setup process; each test process needs them locally.
    # Rather than eagerly load on every boot, populate lazily from DUMMY_DATA_PATHS on first
    # access so test files that never touch dummy data skip the file read entirely. The
    # @dummy_data_loaded guard makes the default load happen exactly once (and lets
    # load_dummy_data reference @dummy_data_hash directly without recursing through here).
    def self.dummy_data_hash
      unless @dummy_data_loaded
        @dummy_data_loaded = true
        load_dummy_data(DUMMY_DATA_PATHS)
      end
      @dummy_data_hash
    end

    # only for local testing
    def self.cli_options
      options = {}
      OptionParser.new { |opts|
        opts.on('-i', '--ignore_preparations') { |ignore_preparations| options[:ignore_preparations] = ignore_preparations || false }
      }.parse!
      options
    rescue StandardError
      options
    end

    # A `related` link attaches its parent concept to every content its child classifies, so
    # content tagged "Test Veranstaltung geplant" also collects "Test1". The pre-concept fixture
    # wrote two classification_groups per alias, its own primary plus the mapped one; the primary
    # is now the concept itself, so only the mapping is left to assert.
    def self.load_classifications(paths)
      importer = DataCycleCore::MasterData::Concepts::ConceptImporter.new(paths: paths)
      importer.import

      {
        'Test1' => 'Test Veranstaltung geplant',
        'Test2' => 'Test Veranstaltung abgesagt'
      }.each do |name, mapped_name|
        concept = DataCycleCore::Concept.find_by(name:)
        mapped = DataCycleCore::Concept.find_by(name: mapped_name)
        next if concept.nil? || mapped.nil? || concept.mapped_concept_ids == [mapped.id]

        concept.update(mapped_concept_ids: [mapped.id])
      end
    end

    def self.load_templates(paths)
      template_importer = DataCycleCore::MasterData::Templates::TemplateImporter.new(template_paths: paths)
      template_importer.import

      template_importer.render_mixin_errors
      template_importer.render_errors
    end

    def self.load_external_systems(paths)
      errors = DataCycleCore::MasterData::ImportExternalSystems.import_all(validation: true, paths:)

      return if errors.blank?

      Rails.logger.debug 'the following errors were encountered during import:'
      Rails.logger.debug errors
    end

    # Populate the in-memory dummy-data hash from the given fixture paths. Normally invoked
    # lazily by dummy_data_hash with DUMMY_DATA_PATHS; references @dummy_data_hash directly
    # (initializing it if needed) so it doesn't recurse back through the lazy getter.
    def self.load_dummy_data(paths)
      @dummy_data_hash ||= CONTENT_TABLES.index_with { {} }
      paths.each do |path|
        CONTENT_TABLES.each do |content_table_name|
          files = path.join(content_table_name.to_s, '*.json')

          file_names = Dir[files]
          file_names.each do |file_name|
            file_base_name = File.basename(file_name, '.json')
            json_data = JSON.parse(ERB.new(File.read(file_name)).result)
            @dummy_data_hash[content_table_name.to_sym][file_base_name.to_sym] = json_data
          end
        end
      end
    end

    def self.load_user_roles
      DataCycleCore::Role.where(rank: 0).first_or_create({ name: 'guest' })
      DataCycleCore::Role.where(rank: 1).first_or_create({ name: 'external_partner' })
      DataCycleCore::Role.where(rank: 2).first_or_create({ name: 'standard' })
      DataCycleCore::Role.where(rank: 3).first_or_create({ name: 'editor_market_office' })
      DataCycleCore::Role.where(rank: 4).first_or_create({ name: 'basic_editor' })
      DataCycleCore::Role.where(rank: 5).first_or_create({ name: 'super_editor' })
      DataCycleCore::Role.where(rank: 10).first_or_create({ name: 'admin' })
      DataCycleCore::Role.where(rank: 99).first_or_create({ name: 'super_admin' })
      DataCycleCore::Role.where(rank: 100).first_or_create({ name: 'system_admin' })
    end

    # @admin holds super_admin rather than the highest ranked role: the highest is system_admin,
    # and User#system_admin_requires_oauth rejects a user holding it unless that user has OAuth
    # providers - which only @system_admin below has. load_user_roles creates rank 100 in every
    # app, so the highest ranked role is system_admin everywhere.
    #
    # Each user is saved with first_or_create!, so one that cannot be saved aborts the preparation
    # here rather than leaving a later step to fail on a nil user - create_user_group did, on the
    # @admin this method silently failed to create.
    def self.create_users
      @admin = DataCycleCore::User.where(email: 'admin@datacycle.at').first_or_create!({
        given_name: 'Administrator',
        password: 'PME_jeh0nek4tbf8mea',
        role_id: DataCycleCore::Role.super_admin.id,
        confirmed_at: 1.day.ago
      })
      @guest = DataCycleCore::User.where(email: 'guest@datacycle.at').first_or_create!({
        given_name: 'Guest',
        family_name: 'User',
        password: 'vdr5pmx@juv9BMJ6ujt',
        role_id: DataCycleCore::Role.find_by(name: 'guest')&.id,
        confirmed_at: 1.day.ago,
        access_token: SecureRandom.hex
      })
      @system_admin = DataCycleCore::User.where(email: 'system_admin@datacycle.at').first_or_create!({
        given_name: 'System',
        family_name: 'Administrator',
        password: 'PME_jeh0nek4tbf8mea',
        role_id: DataCycleCore::Role.find_by(name: 'system_admin')&.id,
        providers: { keycloak: 'raw-data-test-user' },
        confirmed_at: 1.day.ago
      })
    end

    def self.create_user_group
      @test_group = DataCycleCore::UserGroup.where(name: 'TestUserGroup').first_or_create

      user_group = DataCycleCore::UserGroup.find_or_create_by!(name: 'Administrators')
      DataCycleCore::UserGroupUser.find_or_create_by!(
        user_group_id: user_group.id,
        user_id: DataCycleCore::User.find_by(email: 'admin@datacycle.at').id
      )
    end

    # Populate a database with everything the test suite expects to already exist before any
    # test runs: classifications, external systems, templates, user roles, the default users and
    # the admin user group, plus the postgres dictionary mappings. This used to run inline in
    # test_helper.rb on every boot; it now runs once per worker database during `dc:test:setup`
    # so the test processes boot without redoing it. Idempotent (first_or_create / importers).
    # Note: load_dummy_data is intentionally NOT here — it only fills an in-memory, per-process
    # hash (discarded when this setup process exits), so it must run in each test process. It now
    # does so lazily on first access (see dummy_data_hash), not as a setup or boot step.
    def self.prepare_database!(root = Rails.root)
      if configured_master_data_paths?
        # nil makes every importer fall back to the paths the app configured
        load_classifications(nil)
        load_external_systems(nil)
        load_templates(nil)
      else
        load_classifications([root.join('..', 'data_types', 'data_definitions', 'data_cycle_test')])
        load_external_systems([root.join('..', 'fixtures', 'external_systems')])
        load_templates(
          [
            root.join('..', 'data_types', 'data_definitions', 'data_cycle_test'),
            root.join('..', 'data_types', 'attributes'),
            root.join('..', 'data_types', 'models')
          ]
        )
      end

      load_user_roles
      create_users
      create_user_group
      DataCycleCore::PgDictMapping.upsert_missing
    end

    # Only the engine's dummy app keeps its master data next to Rails.root (test/data_types,
    # test/fixtures) and configures no paths for it. A host project mounting the engine points
    # the importers at its own directories in an initializer, and there the relative paths above
    # would resolve *outside* the project and silently load nothing.
    def self.configured_master_data_paths?
      DataCycleCore.template_path.present? || DataCycleCore.default_template_paths.present?
    end

    def self.create_content(template_name:, data_hash:, user: nil, prevent_history: false, save_time: Time.zone.now, version_name: nil, source: nil)
      return if template_name.blank? || data_hash.blank?

      data_hash = data_hash.dup.with_indifferent_access

      @content  = DataCycleCore::Thing
        .where({ template_name: })
        .where_value(data_hash.slice('given_name', 'family_name'))
        .where_translated_value(data_hash.slice('name'))
        .first

      return @content.reload if @content.present?

      @content = DataCycleCore::Thing.new(template_name:)

      return if @content.template_missing?

      @content.created_at = save_time
      @content.updated_at = save_time
      @content.created_by = user&.id if user.present?
      @content.external_key = data_hash['external_key'] if data_hash.key?('external_key')
      @content.external_source_id = data_hash['external_source_id'] if data_hash.key?('external_source_id')
      @content.save!(touch: false)

      @content.set_data_hash(
        data_hash:,
        new_content: true,
        current_user: user || User.find_by(email: 'tester@datacycle.at'),
        update_search_all: false,
        prevent_history:,
        save_time:,
        version_name:,
        source:
      )

      @content
    end

    def self.generate_schedule(dtstart, dtend, duration, frequency: 'daily', week_days: [])
      schedule = DataCycleCore::Schedule.new
      untild = dtend
      end_time = dtstart + duration if duration.present?
      untildt = DataCycleCore::Schedule.until_as_utc(untild, dtstart)
      schedule.schedule_object = IceCube::Schedule.new(dtstart, { end_time:, duration: duration&.to_i }) do |s|
        case frequency
        when 'daily'
          s.add_recurrence_rule(IceCube::Rule.daily.hour_of_day(dtstart.hour).until(untildt))
        when 'weekly'
          s.add_recurrence_rule(IceCube::Rule.weekly.until(untildt).day(week_days))
        when 'monthly'
          s.add_recurrence_rule(IceCube::Rule.monthly.until(untildt))
        end
      end
      schedule
    end

    def self.create_watch_list(name: nil)
      return if name.blank?

      DataCycleCore::WatchList.find_or_create_by(full_path: name, user_id: DataCycleCore::User.find_by(email: 'tester@datacycle.at').id) do |wl|
        wl.api = true
      end
    end

    def self.excepted_attributes(model = nil)
      return EXCEPTED_ATTRIBUTES[:common] + EXCEPTED_ATTRIBUTES[model.to_sym] if model.present?

      EXCEPTED_ATTRIBUTES[:common]
    end

    def self.load_dummy_data_hash(model, name)
      dummy_data_hash.dig(model.to_sym, name.to_sym).dup
    end
  end
end
