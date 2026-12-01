# frozen_string_literal: true

module DataCycleCore
  module Feature
    class TransitiveClassificationPath < Base
      # The triggers each collected_concept_contents generator runs on, by table. update_triggers
      # enables the set of the active mode and disables the other one.
      TRANSITIVE_TRIGGERS = {
        'concept_paths_transitive' => [
          'generate_ccc_relations_transitive_trigger',
          'generate_ccc_relations_transitive_update_trigger',
          'delete_ccc_relations_transitive_trigger'
        ],
        'concept_contents' => [
          'delete_ccc_relations_transitive_trigger',
          'generate_ccc_relations_transitive_trigger',
          'update_ccc_relations_transitive_trigger'
        ],
        'concept_schemes' => ['concept_schemes_update_transitive_paths_trigger'],
        'concepts' => [
          'concepts_create_transitive_paths_trigger',
          'concepts_update_transitive_paths_trigger',
          'concepts_delete_transitive_paths_trigger',
          'concepts_update_transitive_ccc_scheme_trigger'
        ],
        'concept_links' => [
          'concept_links_create_transitive_paths_trigger',
          'concept_links_update_transitive_paths_trigger',
          'concept_links_delete_transitive_paths_trigger'
        ]
      }.freeze

      NON_TRANSITIVE_TRIGGERS = {
        'concept_paths' => [
          'generate_collected_concept_content_relations_trigger',
          'update_collected_concept_content_relations_trigger'
        ],
        'concept_contents' => [
          'generate_collected_concept_content_relations_trigger_1',
          'generate_collected_concept_content_relations_trigger_2',
          'update_collected_concept_content_relations_trigger_1'
        ],
        'concepts' => ['concepts_update_ccc_scheme_trigger'],
        'concept_links' => [
          'delete_concept_links_ccc_relations_trigger_1',
          'generate_concept_links_ccc_relations_trigger_4',
          'update_concept_links_ccc_relations_trigger_4'
        ]
      }.freeze

      class << self
        # Switches the triggers over to the generator of the active mode.
        #
        # @param update_jobs [Boolean] enqueue the rebuild of the path tables and of
        #   collected_concept_contents the switch calls for
        def update_triggers(update_jobs = true)
          return unless ActiveRecord::Base.connection.table_exists?('concept_paths_transitive')

          existing = existing_triggers
          statements = trigger_switches(TRANSITIVE_TRIGGERS, enabled?, existing) + trigger_switches(NON_TRANSITIVE_TRIGGERS, !enabled?, existing)

          ActiveRecord::Base.connection.execute(statements.join(' '))

          DataCycleCore::RebuildClassificationMappingsJob.perform_later if update_jobs
        rescue ActiveRecord::NoDatabaseError
          nil
        end

        def rebuild_transitive_tables!
          if enabled?
            ActiveRecord::Base.connection.execute <<~SQL.squish
              SET LOCAL statement_timeout = 0;
              SELECT public.upsert_concept_paths_transitive (ARRAY_AGG(id)) FROM concepts;
            SQL
          else
            ActiveRecord::Base.connection.execute <<~SQL.squish
              SET LOCAL statement_timeout = 0;
              SELECT public.upsert_concept_paths (ARRAY_AGG(id)) FROM concepts;
            SQL
          end

          rebuild_ccc!

          return if Rails.env.test?

          DataCycleCore::RunTaskJob.perform_later('db:maintenance:vacuum', [true, 'concept_paths|concept_paths_transitive|collected_concept_contents'])
        end

        # Regenerates collected_concept_contents with the generator of the active mode.
        #
        # @param thing_ids [Array<String>, nil] the things to regenerate; nil stands for every thing
        def rebuild_ccc!(thing_ids = nil)
          generator = enabled? ? 'generate_collected_concept_content_relations_transitive' : 'generate_collected_concept_content_relations'
          things = thing_ids.nil? ? 'SELECT array_agg(things.id) FROM things' : ActiveRecord::Base.sanitize_sql(['SELECT ARRAY[?]::uuid[]', thing_ids])

          ActiveRecord::Base.connection.execute <<~SQL.squish
            SET LOCAL statement_timeout = 0;
            SELECT public.#{generator} ((#{things}));
          SQL
        end

        private

        # A database replaying its migrations reaches 20260907120000, which calls update_triggers,
        # before the migrations that create the later triggers of these lists - so a trigger that
        # does not exist yet is left out rather than failing the replay.
        # test/models/feature/transitive_classification_path_test.rb pins that every listed trigger
        # exists once all migrations ran.
        #
        # @return [Array<String>] the ALTER TABLE statements switching +triggers+ on or off
        def trigger_switches(triggers, enable, existing)
          triggers.flat_map do |table, names|
            names
              .select { |name| existing.include?([table, name]) }
              .map { |name| "ALTER TABLE #{table} #{enable ? 'ENABLE' : 'DISABLE'} TRIGGER #{name};" }
          end
        end

        # @return [Set<Array(String, String)>] [table, trigger] of every trigger the schema holds
        def existing_triggers
          ActiveRecord::Base.connection.select_rows('SELECT tgrelid::regclass::text, tgname FROM pg_trigger WHERE NOT tgisinternal').to_set
        end
      end
    end
  end
end
