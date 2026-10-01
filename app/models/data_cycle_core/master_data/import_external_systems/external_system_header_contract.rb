# frozen_string_literal: true

module DataCycleCore
  module MasterData
    module ImportExternalSystems
      class ExternalSystemHeaderContract < DataCycleCore::MasterData::Contracts::GeneralContract
        register_macro(:filter_config) do
          key.failure('incompatible filter config for webhooks, endpoints cannot be used in combination with specific filters') if value&.key?(:endpoints) && value&.keys&.except(:endpoints).present?
        end

        # Regex for matching if a string can be interpreted as a valid ActiveSupport::Duration
        # Should match things like 1.day, 2.hours, 3.months, 5.year, ...
        schema do
          required(:name) { str? }
          required(:identifier) { str? }
          optional(:credentials).maybe { array? | hash? }
          optional(:deactivated) { bool? }
          optional(:module_base).maybe(:ruby_module_or_class?)
          optional(:default_options).maybe(:hash) do
            optional(:locales).each { str? & included_in?(I18n.available_locales.map(&:to_s)) }
            optional(:error_notification).hash do
              optional(:emails).each { str? & format?(Devise.email_regexp) }
              optional(:grace_period) { str? }
            end
            optional(:ai_model) { str? }
            optional(:queue) { str? }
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
