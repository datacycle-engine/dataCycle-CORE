# frozen_string_literal: true

module DataCycleCore
  module ExternalSystemExtensions
    module Import
      def sorted_step_config_by_type(type)
        full_sorted_steps(type.to_sym).map do |k|
          config = send(:"#{type}_config")[k]
          config.merge('name' => k, 'type' => step_type(config))
        end
      end

      def sorted_step_configs
        steps = []
        steps.concat(sorted_step_config_by_type(:download))
        steps.concat(sorted_step_config_by_type(:import))
        steps
      end

      def relevant_steps_for(source_type, type = nil)
        sorted_step_configs.filter do |step|
          (type.nil? || type == step['type']) &&
            Array.wrap(step['source_type']).include?(source_type)
        end
      end

      # Optionally limits the check to one credential and the steps covered by its run.
      # An unmatched step filter falls back to all relevant steps to avoid vacuous success.
      def source_steps_successful?(source_type, type, credential_key: nil, step_names: nil)
        steps = relevant_steps_for(source_type, type)
        names = normalized_step_names(step_names)
        steps = steps.select { |step| names.include?(step['name'].to_s) }.presence || steps if names.present?

        steps.all? { |step| step_successful?(step, credential_key) }
      end

      def full_sorted_steps(type = :import, &)
        steps = send(:"#{type}_config")
        return [] if steps.blank?

        steps = yield(steps) if block_given?

        steps.sort_by { |_, v| v['sorting'] }.pluck(0)
      end

      def sorted_steps(type = :import, range = nil)
        full_sorted_steps(type) do |steps|
          steps.filter do |_, v|
            v['depends_on'].blank? &&
              (range.nil? || v['sorting'].in?(range))
          end
        end
      end

      def download(options = {}, &)
        raise 'First parameter has to be an options hash!' unless options.is_a?(::Hash)

        success = true
        ts_start = Time.zone.now
        skip_save = options.delete(:skip_save)

        if skip_save.blank?
          self.last_download = ts_start
          save
        end
        broadcast_update(:download, 'running')

        sorted_steps(:download).each do |name|
          update_columns(last_download_time: Time.zone.now - ts_start) if skip_save.blank?
          success &&= download_single(name, options, &)
          update_columns(last_download_time: Time.zone.now - ts_start) if skip_save.blank?
          broadcast_update(:download, 'running')
        end

        if skip_save.blank?
          ts_after = Time.zone.now
          self.last_download_time = ts_after - ts_start

          if success
            self.last_successful_download = ts_start
            self.last_successful_download_time = ts_after - ts_start
          end

          save
        end

        success
      ensure
        broadcast_update(:download)
      end

      def download_range(options = {}, &)
        raise 'First parameter has to be an options hash!' unless options.is_a?(::Hash)

        success = true
        min = options[:min] || 0
        max = options[:max] || Float::INFINITY
        broadcast_update(:download, 'running')

        sorted_steps(:download, min..max).each do |name|
          success &&= download_single(name, options, &)
        end

        success
      ensure
        broadcast_update(:download)
      end

      def timestamp_key_for_step(name, type = nil)
        config = if type.present?
                   send(:"#{type}_config")[name]
                 else
                   download_config[name] || import_config[name]
                 end
        raise "unknown step: #{name}" if config.blank?

        "#{config.key?('import_strategy') ? 'i_' : 'd_'}#{name}"
      end

      def type_and_name_for_step_key(key)
        match = key.match(/\A([di])_(.+)\z/)
        return if match.blank?

        type = match[1] == 'd' ? :download : :import
        name = match[2]

        return type, name
      end

      # Dashboard rows with aggregate and per-credential state.
      # @return [Array<Hash>]
      def sorted_step_times
        [:download, :import].flat_map do |type|
          full_sorted_steps(type).filter_map { |name| step_time_row(name, timestamp_key_for_step(name, type)) }
        end
      end

      # Builds one row without resolving the entire table.
      # @return [Hash, nil]
      def step_time_row(name, key)
        step_row_info(key)&.merge('name' => name, 'key' => key)
      end

      def download_single(name, options = {})
        import_step(name, options, downloader_config!(name))
      end
      alias single_download download_single

      # A step that fails without raising does not stop the run, but last_successful_import is only
      # stamped once every step has succeeded. A step that raises still ends the run.
      # @return [Boolean] whether every step succeeded
      def import(options = {}, &)
        raise 'First parameter has to be an options Hash!' unless options.is_a?(::Hash)

        success = true
        ts_start = Time.zone.now
        update_columns(last_import: ts_start)
        broadcast_update(:import, 'running')

        sorted_steps(:import).each do |name|
          update_columns(last_import_time: Time.zone.now - ts_start)
          success = false unless import_single(name, options, &)
          update_columns(last_import_time: Time.zone.now - ts_start)
          broadcast_update(:import, 'running')
        end

        if success
          update_columns(
            last_successful_import: ts_start,
            last_successful_import_time: Time.zone.now - ts_start
          )
        end

        success
      ensure
        broadcast_update(:import)
      end

      def import_range(options = {}, &)
        raise 'First parameter has to be an options Hash!' unless options.is_a?(::Hash)

        min = options[:min] || 0
        max = options[:max] || Float::INFINITY
        broadcast_update(:import, 'running')

        sorted_steps(:import, min..max).each do |name|
          import_single(name, options, &)
        end
      ensure
        broadcast_update(:import)
      end

      def import_single(name, options = {})
        import_step(name, options, importer_config!(name))
      end
      alias single_import import_single

      def options_for_step(name, options = {}, config = {}, type = :import)
        step_options = (default_options(type)&.dc_deep_dup || {}).deep_symbolize_keys
        step_options.deep_merge!(
          type.to_sym => config.deep_symbolize_keys
            .except(:sorting)
            .merge({ name: name.to_s })
        )
        step_options.deep_merge!(options.deep_symbolize_keys)

        add_locales_for_step!(step_options, type)
        add_credentials_for_step!(step_options) if type == :download

        step_options
      end

      def add_locales_for_step!(options, type)
        options[:locales] = options.dig(type, :locales) ||
                            options[:locales] ||
                            I18n.available_locales
      end

      def add_credentials_for_step!(options)
        return if options.key?(:credentials)

        creds = Array.wrap(credentials || {})
        credential_key = options[:credential_key]

        options[:credentials_index] = credential_index_for_key!(creds, credential_key) if credential_key.present? && options[:credentials_index].blank?

        creds = Array.wrap(creds[options[:credentials_index]]) if options[:credentials_index].present?

        options[:credentials] = creds
      end

      def utility_object_for_step(type, options = {})
        "data_cycle_core/generic/#{type}_object".classify.safe_constantize.new(
          external_source: self,
          **options
        )
      end

      def step_type(step_config)
        step_config.key?('import_strategy') ? :import : :download
      end

      # Runs one configured step, download or import, and records the run in
      # last_import_step_time_info.
      #
      # @param record_step_timestamps [Boolean] false for a run over selected records: recording it
      #   would mark the whole step as synced up to that run, and the next incremental run would skip
      #   everything that changed before it (#52960). A run capped by +max_count+ is a run over
      #   selected records too and is never recorded, whatever this flag says.
      def import_step(name, options = {}, config = {}, record_step_timestamps: true)
        raise "missing config for name: #{name}" if config.blank?

        last_start = Time.zone.now
        type = step_type(config)
        ensure_activated!(type)
        full_options = options_for_step(name, options, config, type)
        record_step_timestamps &&= full_options[:max_count].blank?
        credential_key = credential_key_for_run(full_options)
        strategy = full_options.dig(type, :"#{type}_strategy")&.safe_constantize
        raise "Missing strategy for #{name}, options given: #{full_options}" if strategy.nil?

        json_key = timestamp_key_for_step(name, type)
        strategy_method = strategy.respond_to?(:import_data) ? :import_data : :download_content
        utility_object = utility_object_for_step(type, full_options)

        update_step_timestamp_start(last_start, json_key, credential_key:) if record_step_timestamps

        success = strategy.send(strategy_method, utility_object:, options: full_options)
        success = true unless success.is_a?(FalseClass) # download strategies return true/false, import strategies dont return a normalized value
      rescue StandardError
        success = false
        raise
      ensure
        update_step_timestamp_end(last_start, json_key, success, credential_key:) if record_step_timestamps
      end

      # :nodoc:
      def import_one(name, external_key, options = {}, mode = 'full')
        raise 'no external key given' if external_key.blank?

        import_step(name, options.deep_merge({ mode:, import: { source_filter: { external_id: external_key } } }), importer_config!(name), record_step_timestamps: false)
      end

      # Downloads the record +external_key+ of step +name+. Only an endpoint that reads
      # +external_keys+ limits the download to that record; any other endpoint runs the step's full
      # download.
      def download_one(name, external_key)
        import_step(name, { external_keys: Array.wrap(external_key), mode: 'full' }, downloader_config!(name), record_step_timestamps: false)
      end

      private

      def importer_config!(name)
        import_config[name].presence || raise("unknown importer name: #{name}")
      end

      def downloader_config!(name)
        download_config[name].presence || raise("unknown downloader name: #{name}")
      end

      # Checks one credential when scoped, otherwise every effective credential entry.
      # Missing history fails closed.
      def step_successful?(step, credential_key = nil)
        return credential_step_successful?(step, credential_key) if credential_key.present?

        entries = effective_step_entries(timestamp_key_for_step(step['name'], step['type']))
        return false if entries.blank?

        entries.all? { |entry| step_entry_successful?(entry) }
      end

      def credential_step_successful?(step, credential_key)
        last_successful_try(step['name'], step['type'], credential_key:)
          &.>=(last_try(step['name'], step['type'], credential_key:))
      end

      def step_entry_successful?(entry)
        successful_try = entry['last_successful_try']&.in_time_zone
        return false if successful_try.blank?

        successful_try >= (entry['last_try']&.in_time_zone || successful_try)
      end

      # Normalizes an array or pipe-separated list of step names.
      # @return [Array<String>]
      def normalized_step_names(step_names)
        Array.wrap(step_names).flat_map { |name| name.to_s.split('|') }.map(&:squish).compact_blank
      end

      # Uses scoped timestamps only for valid keys on multi-credential systems.
      def credential_key_for_run(full_options)
        creds = Array.wrap(credentials)
        return if creds.size <= 1

        key = full_options[:credential_key]
        return if key.blank?

        credential_index_for_key!(creds, key)
        key
      end

      # @return [Integer]
      def credential_index_for_key!(creds, key)
        index = creds.index { |item| item.is_a?(::Hash) && item['credential_key'] == key }
        raise "Error: credential not found for key: #{key}!" if index.nil?

        index
      end

      def update_step_info(step_key, info, credential_key: nil)
        set_import_step_time_info(step_key, info, credential_key:)
        save if persisted?
        invalidate_last_download_and_import
      end

      def update_step_timestamp_start(timestamp, step_key, credential_key: nil)
        # After the write the step always has a row.
        row_was_missing = step_time_row_for(step_key).blank?

        update_step_info(step_key, { last_try: timestamp, status: 'running' }, credential_key:)
        broadcast_step_update(step_key, row_was_missing:)
      end

      def update_step_timestamp_end(timestamp, step_key, success, credential_key: nil)
        info = step_end_info(timestamp, success, existing_failing_since(step_key, credential_key:))
        update_step_info(step_key, info, credential_key:)
        broadcast_step_update(step_key)
      end

      # Builds final state without persisting it, allowing batched updates.
      # @return [Hash]
      def step_end_info(timestamp, success, existing_failing_since = nil)
        duration = Time.zone.now - timestamp
        return { last_try_time: duration, status: 'error', failing_since: existing_failing_since || timestamp } unless success

        { last_try_time: duration, status: 'finished', last_successful_try: timestamp, last_successful_try_time: duration, failing_since: nil }
      end

      # The entry's own failing_since before this run's write, scoped exactly as the write is.
      # @return [ActiveSupport::TimeWithZone, nil]
      def existing_failing_since(step_key, credential_key: nil)
        entry = if credential_key.present?
                  last_import_step_time_info.dig(step_key, 'credentials', credential_key)
                else
                  last_import_step_time_info[step_key]
                end

        entry&.dig('failing_since')&.in_time_zone
      end

      def broadcast_update(type, status = nil)
        data = last_download_and_import
        data[:"last_#{type}_status"] = status if status.present?

        TurboService.broadcast_localized_update_to(
          'admin_dashboard_import_modules',
          target: "import-timestamps-title-#{id}",
          partial: 'data_cycle_core/dash_board/import_timestamps_title',
          locals: { import_data: data }
        )

        TurboService.broadcast_localized_update_to(
          'admin_dashboard_import_modules',
          target: "#{type}-timestamps-#{id}",
          partial: 'data_cycle_core/dash_board/import_timestamps',
          locals: { data:, type: }
        )
      end

      # Replaces one row, or the table when the row did not previously exist.
      # @param step_key [String, nil] the entry that was written, e.g. 'd_events'; nil sends the table
      # @param row_was_missing [Boolean] whether the step had no row before the write
      def broadcast_step_update(step_key = nil, row_was_missing: false)
        row = step_time_row_for(step_key) if step_key.present? && !row_was_missing
        return broadcast_all_step_updates if row.blank?

        TurboService.broadcast_localized_replace_to(
          'admin_dashboard_import_modules',
          target: "step-timestamp-#{id}-#{step_key}",
          partial: 'data_cycle_core/dash_board/import_step',
          locals: { value: row, external_source_id: id }
        )
      end

      def broadcast_all_step_updates
        TurboService.broadcast_localized_update_to(
          'admin_dashboard_import_modules',
          target: "import-steps-#{id}",
          partial: 'data_cycle_core/dash_board/import_steps',
          locals: { times: sorted_step_times, external_source_id: id }
        )
      end

      # Resolves a row from its d_/i_ timestamp key.
      # @return [Hash, nil]
      def step_time_row_for(step_key)
        step_time_row(type_and_name_for_step_key(step_key.to_s)&.last, step_key)
      end
    end
  end
end
