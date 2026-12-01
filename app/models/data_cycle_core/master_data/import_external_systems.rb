# frozen_string_literal: true

module DataCycleCore
  module MasterData
    module ImportExternalSystems
      extend ExtendsResolution
      extend StepPositions

      PROPERTIES_WITH_MODULE_PATHS = [
        'endpoint',
        'download_strategy',
        'import_strategy',
        'module',
        'strategy'
      ].freeze

      DEFAULTS = {
        'name' => nil,
        'identifier' => nil,
        'credentials' => nil,
        'config' => nil,
        'default_options' => nil,
        'deactivated' => false,
        'module_base' => nil
      }.freeze

      DEFAULT_MODULE_BASES = {
        'Import' => 'DataCycleCore::Generic::Common',
        'Download' => 'DataCycleCore::Generic::Common',
        'Export' => 'DataCycleCore::Export::Generic'
      }.freeze

      STRATEGIES_WITH_TRANSFORMATIONS = [
        'DataCycleCore::Generic::Common::ImportContents',
        'DataCycleCore::Generic::Common::ImportSyncs'
      ].freeze

      # Clears every system's credentials before it saves, since the database may be a copy of
      # production, but saves nothing unless every config passes: a failing config stops the deploy,
      # and clearing first would leave its system without credentials until a deploy passes. Only in
      # development are they cleared even then, so a local production copy keeps none for its jobs.
      #
      # @return [Array<String>, nil] the errors, nil when no config was found
      def self.import_all(paths: nil, validation: true)
        systems = []
        errors = load_all(validation:, paths:) { |data| systems << data }

        DataCycleCore::ExternalSystem.update_all(credentials: nil) if errors.blank? || Rails.env.development?
        return errors if errors.present?

        systems.each do |data|
          external_system = DataCycleCore::ExternalSystem.find_by(identifier: data['identifier']) || DataCycleCore::ExternalSystem.find_or_initialize_by(name: data['name'])
          external_system.attributes = data
          external_system.save
        end

        errors
      end

      def self.validate_all(paths: nil)
        load_all(paths:, validation: true)
      end

      # @param paths [Array<Pathname>, nil] the directories to read, configured_paths unless given
      # @return [Array<String>] the names of the external systems their YAML files define
      def self.configured_names(paths: nil)
        names = []
        load_all(paths:, validation: false) { |data| names << data['name'] }
        names
      end

      def self.load_all(paths: nil, validation: true)
        errors = []
        paths = paths.present? ? Array.wrap(paths) : configured_paths
        paths = paths.flatten.compact.flat_map { |p| [p, p.join(Rails.env)] }

        file_paths = Dir.glob(Array.wrap(paths.map { |p| p.join('*.yml') }))
        file_paths.uniq!

        if file_paths.blank?
          puts AmazingPrint::Colors.yellow('INFO: no external systems found') # rubocop:disable Rails/Output
          return
        end

        raw_systems = []
        file_paths.each do |file_name|
          data = YAML.safe_load(File.open(file_name), permitted_classes: [Symbol], aliases: true)
          raw_systems << { file_name: file_name, data: data }
        rescue StandardError => e
          errors.push("#{file_name} => could not access the YML File (Message: #{e.message}, Backtrace: #{e.backtrace.first})")
        end

        add_missing_identifiers!(raw_systems)

        extended_systems = []
        extend_external_systems!(raw_systems, extended_systems, errors)

        extended_systems.each do |system|
          data = system[:data]
          next if data['abstract']

          transform_data!(data)

          if validation
            error = validate(data.deep_symbolize_keys)
            errors.concat(error)
          end

          yield data if block_given? && error.blank?
        rescue StandardError => e
          errors.push("#{system[:file_name]} => processing error (Message: #{e.message}, Backtrace: #{e.backtrace.first})")
        end

        errors
      end

      # The paths of both settings, ordered by the engine each lies in: the core, then the gems in the
      # order they register, then the project. Of two systems with the same identifier the later one
      # is kept, so the project's own config wins whichever setting a project or gem lists its path in.
      #
      # @return [Array<Pathname>]
      def self.configured_paths
        engines = Rails.application.railties.grep(Rails::Engine).push(Rails.application)
        paths = [DataCycleCore.external_sources_path, DataCycleCore.external_systems_path].flatten.compact

        paths.sort_by.with_index { |path, index| [owning_engine_index(path, engines), index] }
      end

      # A gem vendored into the project lies inside both roots, so the longest root owns the path;
      # a path inside no engine counts as the project's.
      def self.owning_engine_index(path, engines)
        path = Pathname.new(path).expand_path.to_s
        owners = engines.each_index.select { |index| path.start_with?("#{engines[index].root}/") }

        owners.max_by { |index| engines[index].root.to_s.length } || (engines.size - 1)
      end

      def self.add_missing_identifiers!(external_systems)
        external_systems.each do |e_system|
          data = e_system[:data]
          data['identifier'] ||= data['name']
        end
      end

      def self.transform_data!(data)
        return if data.blank?

        data['identifier'] ||= data['name']
        module_base = data['module_base']

        add_import_defaults!(data.dig('config', 'download_config'), module_base)
        add_import_defaults!(data.dig('config', 'import_config'), module_base)
        add_export_defaults!(data.dig('config', 'export_config'), module_base)
        add_default_transformations!(data, module_base)

        data.reverse_merge!(DEFAULTS)
        data.slice!(*DEFAULTS.keys)
        data
      end

      def self.add_default_transformations!(data, module_base)
        return if data.blank?

        if data.dig('default_options', 'transformations').present?
          data['default_options']['transformations'] = full_module_path(module_base, data['default_options']['transformations'], 'Import')
        elsif data.dig('config', 'download_config')&.any? { |_, v| v['import_strategy']&.in?(STRATEGIES_WITH_TRANSFORMATIONS) } ||
              data.dig('config', 'import_config')&.any? { |_, v| v['import_strategy']&.in?(STRATEGIES_WITH_TRANSFORMATIONS) }
          data['default_options'] ||= {}
          data['default_options']['transformations'] = full_module_path(module_base, 'Transformations', 'Import')
        end
      end

      def self.add_export_defaults!(data, module_base)
        return if data.blank?

        data.each do |key, value|
          if value.is_a?(::Hash)
            append_module_base!(value, module_base, 'Export')
          else
            data[key] = transform_module_paths(key, value, module_base, 'Export')
          end
        end
      end

      def self.add_import_defaults!(data, module_base)
        return if data.blank?

        sort_steps_by_position!(data)

        data.each.with_index(1) { |(key, value), index|
          next if value.blank?

          value['sorting'] = index

          append_source_type!(value, key)
          append_module_base!(value, module_base, 'Import')
        }.compact_blank!
      end

      def self.append_source_type!(value, key)
        return if value.key?('source_type')

        strategy = (value['import_strategy'] || value['download_strategy'])&.safe_constantize
        value['source_type'] = key unless strategy.try(:source_type?).is_a?(FalseClass)
      end

      def self.append_module_base!(value, module_base, namespace = 'Import')
        return if value.blank?

        value.each do |key, v|
          value[key] = transform_module_paths(key, v, module_base, namespace)
        end

        value
      end

      def self.transform_module_paths(key, value, module_base, namespace = 'Import')
        return value if value.blank?

        case value
        when Hash
          value.to_h { |k, v| [k, transform_module_paths(k, v, module_base, namespace)] }
        when Array
          value.map { |v| transform_module_paths(nil, v, module_base, namespace) }
        when String
          key&.in?(PROPERTIES_WITH_MODULE_PATHS) ? full_module_path(module_base, value, namespace) : value
        else
          value
        end
      end

      def self.full_module_path(module_base, module_name, namespace = 'Import')
        return module_name if module_name.safe_constantize&.class&.in?([Module, Class])

        module_bases = []
        module_bases << module_base if module_base.present?
        module_bases << "#{module_base}::#{namespace}" if module_base.present? && namespace.present?
        module_bases << DEFAULT_MODULE_BASES[namespace] if DEFAULT_MODULE_BASES.key?(namespace)

        first_existing_module_path(module_name, module_bases) || module_name
      end

      def self.first_existing_module_path(module_name, module_bases)
        module_bases.reduce(nil) do |_, module_base|
          module_path = "#{module_base}::#{module_name}"
          break module_path if module_path.safe_constantize&.class&.in?([Module, Class])
        end
      end

      def self.validate(data_hash)
        validation_hash = data_hash.deep_symbolize_keys
        validate_header = ExternalSystemHeaderContract.new

        errors = validate_header.call(validation_hash).errors.map do |error|
          "#{data_hash[:name]}.#{error.path.join('.')} => #{error}"
        end

        [:import_config, :download_config].each do |config_key|
          data = validation_hash.dig(:config, config_key) || {}
          validator = ExternalSystemStepContract.new
          validator.steps = data

          if data.is_a?(Hash)
            data.each do |key, value|
              validator.call(value).errors.each do |error|
                error_path = [data_hash[:name], 'config', config_key, key, *error.path].compact_blank.join('.')
                errors.push("#{error_path} => #{error}")
              end
            end
          else
            errors.push("#{data_hash[:name]}.config.#{config_key} => Import config must be a Hash")
          end
        end

        errors
      end
    end
  end
end
