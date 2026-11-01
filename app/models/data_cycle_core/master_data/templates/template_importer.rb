# frozen_string_literal: true

module DataCycleCore
  module MasterData
    module Templates
      # Loads, validates, and imports template definitions from YAML files into the database,
      # handling template inheritance, mixins, aggregates, and property transformations.
      class TemplateImporter
        include Extensions::Position
        include Extensions::Visible
        include Extensions::Geographic
        include Extensions::Required

        CONTENT_SETS = [:creative_works, :events, :media_objects, :organizations, :persons, :places, :products, :things, :intangibles].freeze

        attr_reader :duplicates, :mixin_errors, :errors, :mixin_paths, :templates

        def initialize(validation: true, template_paths: nil)
          @validation = validation
          @template_paths = template_paths.presence || [DataCycleCore.default_template_paths, DataCycleCore.template_path].flatten.uniq.compact
          @template_paths = @template_paths.flat_map { |p| [p, p.join(Rails.env)] }
          @duplicates = {}
          @errors = []
          @mixin_paths = []

          mixins_importer = MixinsImporter.new(template_paths: @template_paths)
          mixins_importer.import
          @mixins = mixins_importer.mixins
          @mixin_errors = mixins_importer.errors

          return if @mixin_errors.present?

          @template_definitions = []
          @extended_templates = []
          @templates = []

          load_templates

          @validator = TemplateValidator.new(templates: @templates)
        end

        def import
          return unless valid?

          @validator.validate

          return @errors.concat(@validator.errors) unless @validator.valid?

          ActiveRecord::Base.transaction(joinable: false, requires_new: true) do
            begin
              ActiveRecord::Base.connection.exec_query('SET LOCAL statement_timeout = 0;')
              update_templates
              update_schema_types

              refresh_materialized_views
            rescue StandardError => e
              @errors.push("import error => #{e}")
            end

            raise ActiveRecord::Rollback if @errors.present?
          end

          trigger_code_reload! if Rails.env.development? && valid?
          invalidate_open_api_document_cache if valid?
        end

        def validate
          return unless valid?

          @validator.validate

          @errors.concat(@validator.errors)
        end

        def valid?
          @errors.blank? && @mixin_errors.blank?
        end

        # rubocop:disable Rails/Output
        def render_duplicates
          return if @duplicates.blank?

          puts 'INFO: the following templates are overwritten:'
          ap @duplicates
        end

        def render_mixin_errors
          return if @mixin_errors.blank?

          puts 'the following mixins have multiple definitions or file_name does not match mixin name:'
          ap @mixin_errors
        end

        def render_errors
          return if @errors.blank?

          puts AmazingPrint::Colors.red('🔥 the following errors were encountered during import:')
          ap @errors
        end

        def render_mixin_paths
          return if @mixin_paths.blank?

          puts 'the following mixins were used for properties:'
          ap @mixin_paths.sort
        end
        # rubocop:enable Rails/Output

        private

        # A template import always runs as a rake process in the web container, never in the Puma
        # server or the jobs container, so the in-process cache reset in #update_templates clears only
        # its own short-lived caches and leaves both of those serving stale templates. Touch a watched
        # source file instead — both reload code in development, discarding the class-level caches on
        # ThingTemplate/ExternalSystem (ivars on reloadable models): Puma on its next request, a worker
        # on its next job, since Rails wraps ActiveJob execution in the reloader. We touch
        # thing_template.rb, the file whose class owns the cache. Production has no reloading and
        # relies on the redeploy that ships the template change to restart its workers.
        def trigger_code_reload!
          thing_template_file = DataCycleCore::Engine.root.join('app', 'models', 'data_cycle_core', 'thing_template.rb')

          FileUtils.touch(thing_template_file) if thing_template_file.present?
        end

        # ThingTemplate.upsert_all (#update_templates) bypasses AR callbacks entirely, so this
        # cannot be an after_commit hook on ThingTemplate -- it has to run here, right after an
        # import actually changes template data. Clears OpenApi::DocumentBuilder's per-locale cache.
        #
        # The key comes from the builder itself (.cache_key) and is NOT rebuilt here: spelled out
        # as a literal, the delete hit nothing once the allowlist fingerprint was introduced — with
        # no error, just a document that did not show the import for up to an hour.
        def invalidate_open_api_document_cache
          I18n.available_locales.each { |locale| Rails.cache.delete(DataCycleCore::OpenApi::DocumentBuilder.cache_key(locale)) }
        end

        def update_templates
          # Get Mapping of Rails Engines and their root paths
          # Rails.application.railties
          #   .filter { |railtie| railtie.is_a?(::Rails::Engine) }
          #   .to_h { |rt| [rt.root.to_s, rt.class.name.delete_suffix('::Engine')] }

          DataCycleCore::ThingTemplate.upsert_all(@templates.map do |t|
            {
              template_name: t[:name],
              schema: t[:data],
              boost: t.dig(:data, :boost),
              content_type: t.dig(:data, :content_type),
              api_schema_types: t[:api_schema_types],
              updated_at: Time.zone.now,
              template_paths: t[:paths]
            }
          end, unique_by: :template_name)

          # upsert_all skips model callbacks, so the after_commit cache invalidation does not fire.
          DataCycleCore::ThingTemplate.reset_template_caches!
        end

        def update_schema_types
          schema_types = []
          tree_label = DataCycleCore::ConceptScheme.create_with(internal: true, external_key: 'SchemaTypes').find_or_create_by!(name: 'SchemaTypes')

          DataCycleCore::ThingTemplate.where.not(content_type: 'embedded').find_each do |thing_template|
            thing_template.schema_types.each do |types|
              next if schema_types.any? { |st| st[:full_path_names] == types }

              schema_types.push({
                path: types
              })
            end
          end

          tree_label.insert_all_concepts_by_path(schema_types)
        end

        def load_templates
          @template_paths.each do |path|
            CONTENT_SETS.each do |set|
              load_templates_from_path(path, set)
            end
          end

          transform_template_definitions!

          @templates
        end

        def load_templates_from_path(template_path, set)
          Dir[File.join(template_path, set.to_s, '*.yml')].each do |path|
            data_templates = Array.wrap(YAML.safe_load(File.open(path.to_s), permitted_classes: [Symbol], aliases: true))

            data_templates.each do |template|
              @template_definitions.push({
                paths: [path],
                data: template[:data],
                set:
              })
            end
          rescue StandardError => e
            @errors.push("error loading YML File (#{path}) => #{e.message}")
          end
        end

        def append_error!(error, data_template, template)
          if error.is_a?(TemplateError)
            @errors.push("#{[data_template[:set], template[:name], error.path].compact.join('.')} => #{error.message}")
          else
            @errors.push("#{data_template[:set]}.#{template[:name]} => #{error.message}")
          end
        end

        def extend_templates!
          while @template_definitions.present?
            begin
              data_template = @template_definitions.shift
              template = data_template[:data]

              unless template_dependencies_ready?(template)
                additional_templates = @template_definitions.extract! do |dt|
                  dt.dig(:data, :name) == template[:name]
                end

                @template_definitions.push(data_template, *additional_templates)
                next
              end

              data = extend_template_data(template:, data_template:)
              next if data.nil?

              append_extended_template!(data:)
            rescue StandardError => e
              append_error!(e, data_template, template)
            end
          end
        end

        def transform_template_definitions!
          extend_templates!

          @extended_templates.each { |dt| append_transformed_template!(dt[:data], dt) }

          add_aggregate_templates!
          add_inverse_aggregate_properties!
          add_inverse_linked_to_text_properties!
          add_reusable_embedded_properties!
          add_auto_geocoding_properties!
          disable_original_property_for_overlays!
          check_priorities_for_geographic_properties!
          add_required_properties!

          add_sorting!
          transform_visibilities!
        end

        def append_transformed_template!(template, data_template)
          return if template[:abstract]

          data = transform_template_data(template:, data_template:)
          return if data.nil?

          append_template!(data:)
        rescue StandardError => e
          append_error!(e, data_template, template)
        end

        def append_template!(data:)
          @templates.push(data)
          @mixin_paths.concat(data[:mixins])
        end

        def add_aggregate_templates!
          return unless DataCycleCore.features.dig(:aggregate, :enabled)

          @templates.each do |data_template|
            next unless data_template.dig(:data, :features, :aggregate, :allowed)

            aggregate_template = AggregateTemplate.new(data: data_template[:data], templates: @templates)
            append_transformed_template!(aggregate_template.import, data_template)
          end
        end

        def add_inverse_aggregate_properties!
          @templates.each do |template|
            next unless template.dig(:data, :features, :aggregate, :aggregate)

            aggregated_templates = Array.wrap(
              template.dig(:data, :properties, AggregateTemplate::AGGREGATE_PROPERTY_NAME, :template_name)
            )

            aggregated_templates.each do |template_name|
              aggregated_template = @templates.find { |v| v[:name] == template_name }

              raise TemplateError.new('features.aggregate.additional_base_templates'), "BaseTemplate missing for #{template_name}" if aggregated_template.nil?

              AggregateTemplate.merge_belongs_to_aggregate_property!(
                data: aggregated_template[:data],
                aggregate_name: template[:name]
              )
            rescue StandardError => e
              append_error!(e, template, template[:data])
            end
          end
        end

        def add_inverse_linked_to_text_properties!
          @templates.each do |template|
            Extensions::LinkedInText.append_linked_to_text_props!(template.dig(:data, :properties))
          end
        end

        def add_reusable_embedded_properties!
          Extensions::ReusableEmbedded.append_reusable_props!(@templates)
        end

        def add_auto_geocoding_properties!
          Extensions::AutoGeocode.append_ownership_props!(@templates)
        end

        def disable_original_property_for_overlays!
          @templates.each do |template|
            Extensions::Overlay.disable_original_properties!(template.dig(:data, :properties))
          end
        end

        def extend_template_data(template:, data_template:)
          transformed_data = TemplateTransformer.merge_base_templates(template:, templates: @extended_templates)

          {
            name: transformed_data[:name],
            paths: data_template[:paths],
            data: transformed_data,
            set: data_template[:set]
          }
        end

        def transform_template_data(template:, data_template:)
          transformer = TemplateTransformer.new(template:, content_set: data_template[:set], mixins: @mixins)
          transformed_data, errors = transformer.transform
          @errors.concat(errors) && return if errors.present?

          {
            name: transformed_data[:name],
            paths: data_template[:paths],
            data: transformed_data,
            set: data_template[:set],
            mixins: transformer.mixin_paths,
            api_schema_types: transformer.api_schema_types,
            pruned_parameters: transformer.pruned_parameters
          }
        end

        def append_extended_template!(data:)
          if (duplicate = @extended_templates.find { |v| v[:name] == data[:name] }).present?
            merge_duplicate_template!(data:, duplicate:)
          else
            @extended_templates.push(data)
          end
        end

        def base_templates_exist?(template, template_names)
          raise TemplateError.new('extends'), "BaseTemplate missing for #{template[:name]}, possibly wrong order of templates" if extends_self_base_missing?(template, template_names)

          template_names.each do |t_name|
            next if @extended_templates.any? { |v| v[:name] == t_name }

            raise TemplateError.new('extends'), "BaseTemplate missing for #{t_name}" unless base_template?(t_name)

            return false
          end

          true
        end

        def template_name(template)
          template[:name].presence ||
            Array.wrap(template[:extends]).first
        end

        def extends_self_base_missing?(template, extends_names)
          t_name = template_name(template)
          extends_self = Array.wrap(extends_names).include?(t_name)

          return false unless extends_self

          @extended_templates.none? { |v| v[:name] == t_name }
        end

        def base_template?(base_name)
          @template_definitions.any? do |v|
            v.dig(:data, :name) == base_name &&
              (
                v.dig(:data, :extends).blank? ||
                Array.wrap(v.dig(:data, :extends)).exclude?(v.dig(:data, :name))
              )
          end
        end

        def overrides_in_queue?(template_name)
          @template_definitions.any? do |v|
            e_names = Array.wrap(v.dig(:data, :extends))
            t_name = template_name(v[:data])

            e_names.include?(template_name) &&
              e_names.include?(t_name)
          end
        end

        def template_dependencies_ready?(template)
          return true unless template.key?(:extends)

          extends_templates = Array.wrap(template[:extends]).dup

          # check if all BaseTemplates for extends templates exist
          return false unless base_templates_exist?(template, extends_templates)

          # remove extends_templates, if template overrides one of its extends templates
          extends_templates.pop if template[:name].blank?
          extends_templates.delete(template[:name]) if extends_templates.include?(template[:name])

          return true if extends_templates.blank?

          # check if any of the extends templates have overrides in queue
          extends_templates.none? { overrides_in_queue?(_1) }
        end

        def merge_duplicate_template!(data:, duplicate:)
          key = "#{data[:set]}.#{data[:name]}"
          @duplicates[key] ||= []
          @duplicates[key].concat(duplicate[:paths])
          @duplicates[key].concat(data[:paths])
          @duplicates[key].uniq!

          duplicate[:paths].concat(data[:paths])
          duplicate[:paths].uniq!
          duplicate.merge!(data.slice(:data, :set))
        end

        def refresh_materialized_views
          views = ActiveRecord::Base.connection.exec_query('SELECT schemaname, matviewname FROM pg_matviews')
          views.each do |v|
            qualified_name = ActiveRecord::Base.connection.quote_table_name("#{v['schemaname']}.#{v['matviewname']}")
            ActiveRecord::Base.connection.exec_query("REFRESH MATERIALIZED VIEW #{qualified_name}")
          end
        end
      end
    end
  end
end
