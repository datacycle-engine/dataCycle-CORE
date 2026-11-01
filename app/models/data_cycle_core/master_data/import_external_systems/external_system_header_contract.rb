# frozen_string_literal: true

module DataCycleCore
  module MasterData
    module ImportExternalSystems
      class ExternalSystemHeaderContract < DataCycleCore::MasterData::Contracts::GeneralContract
        register_macro(:filter_config) do
          key.failure('incompatible filter config for webhooks, endpoints cannot be used in combination with specific filters') if value&.key?(:endpoints) && value&.keys&.except(:endpoints).present?
        end

        register_macro(:iso8601_duration) do
          next if value.blank?

          ActiveSupport::Duration.parse(value)
        rescue ActiveSupport::Duration::ISO8601Parser::ParsingError
          key.failure("'#{value}' is not an ISO 8601 duration (e.g. P2D)")
        end

        error_notification = proc do
          optional(:emails).each { str? & format?(Devise.email_regexp) }
          # ISO 8601 durations (e.g. P2D), checked by the iso8601_duration rules below. grace_period has
          # no default: ExternalSystem#check_for_repeated_failure parses it on every failure, and a
          # blank value would raise there. A per-type error_notification replaces the top-level one as
          # a whole (see ExternalSystem#default_options), so each level needs its own grace_period.
          required(:grace_period).filled(:str?)
          # without it an outage is reported once and then stays silent until the next success
          optional(:repeat_interval) { str? }
        end

        schema do
          required(:name) { str? }
          required(:identifier) { str? }
          optional(:credentials).maybe { array? | hash? }
          optional(:deactivated) { bool? }
          optional(:module_base).maybe(:ruby_module_or_class?)
          optional(:default_options).maybe(:hash) do
            optional(:locales).each { str? & included_in?(I18n.available_locales.map(&:to_s)) }
            optional(:error_notification).hash(&error_notification)
            # ExternalSystem#default_options(type) lets these replace the top-level error_notification
            ['import', 'download'].each do |type|
              optional(type.to_sym).maybe(:hash) { optional(:error_notification).hash(&error_notification) }
            end
            optional(:ai_model) { str? }
            optional(:queue) { str? }
            optional(:page_timeout) { int? & gt?(0) }
            optional(:endpoint).filled(:ruby_class?)
            optional(:transformations).filled(:ruby_module?)
            optional(:primary_system_priority).filled do
              array? | hash do
                required(:module)
                required(:method)
              end
            end
          end
          optional(:config).maybe(:hash) do
            optional(:api_strategy).filled(:ruby_class?)
            optional(:export_config).hash do
              optional(:endpoint).filled(:ruby_class?)
              optional(:filter) { hash? }
              optional(:create).hash do
                required(:strategy).filled(:ruby_module?)
                optional(:filter) { hash? }
              end
              optional(:update).hash do
                required(:strategy).filled(:ruby_module?)
                optional(:filter) { hash? }
              end
              optional(:delete).hash do
                required(:strategy).filled(:ruby_module?)
                optional(:filter) { hash? }
              end
            end
            optional(:refresh_config).maybe(:hash) do
              optional(:endpoint).filled(:ruby_class?)
              required(:strategy).filled(:ruby_module?)
            end
            optional(:download_config).maybe(:hash)
            optional(:import_config).maybe(:hash)
            optional(:transformations).maybe(:hash)
          end
        end

        rule(:credentials).validate(:dc_unique_credentials)
        rule(:credentials).validate(:dc_credential_keys)
        rule('default_options.primary_system_priority').validate(:ruby_module_and_method)

        ['default_options', 'default_options.import', 'default_options.download'].each do |path|
          rule("#{path}.error_notification.grace_period").validate(:iso8601_duration)
          rule("#{path}.error_notification.repeat_interval").validate(:iso8601_duration)
        end

        # A webhook download fails without a step, so its grace period runs from last_successful_download,
        # which a successful webhook call does not move. Without a repeat_interval, a later webhook outage
        # would stay silent until the next successful full #download. check_for_repeated_failure reads one
        # download error_notification for every step, so the interval also re-sends each failing download step.
        rule(:default_options, :config) do
          next if values[:config]&.dig(:api_strategy).blank?

          path = values[:default_options]&.dig(:download, :error_notification).present? ? [:default_options, :download] : [:default_options]
          error_notification = values[:default_options]&.dig(*path.drop(1), :error_notification)
          next if error_notification.blank? || error_notification[:repeat_interval].present?

          key([*path, :error_notification, :repeat_interval]).failure('is required for a system with an api_strategy (webhook), and also re-sends the mail of every failing download step')
        end

        rule('default_options.queue') do
          next if value.blank?

          key.failure("unknown import queue '#{value}', available queues: #{DataCycleCore.importer_queues.join(', ')}") unless DataCycleCore.importer_queues.include?(value.to_sym)
        end

        rule('config.export_config.filter').validate(:filter_config)
        rule('config.export_config.create.filter').validate(:filter_config)
        rule('config.export_config.update.filter').validate(:filter_config)
        rule('config.export_config.delete.filter').validate(:filter_config)

        rule('config.transformations') do
          next if value.blank?

          value.each do |attribute, rules|
            unless rules.is_a?(Array)
              key.failure("#{attribute}: must be an array of rule hashes")
              next
            end

            rules.each_with_index do |rule, i|
              unless rule.is_a?(Hash)
                key.failure("#{attribute}[#{i}]: must be a hash")
                next
              end

              key.failure("#{attribute}[#{i}]: type must be a non-empty string") if rule[:type].blank?
              key.failure("#{attribute}[#{i}]: property must be a non-empty string") if rule[:property].blank?
              key.failure("#{attribute}[#{i}]: values must be an array") unless rule[:values].is_a?(Array)
            end
          end
        end
      end
    end
  end
end
