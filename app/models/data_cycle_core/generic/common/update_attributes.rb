# frozen_string_literal: true

module DataCycleCore
  module Generic
    module Common
      module UpdateAttributes
        def self.import_data(utility_object:, options:)
          DataCycleCore::Generic::Common::ImportFunctions.import_contents(
            utility_object: utility_object.tap { |obj| obj.mode = :full },
            iterator: method(:load_contents).to_proc,
            data_processor: method(:process_content).to_proc,
            options:
          )
        end

        def self.load_contents(filter_object:)
          filter_object.except(:without_deleted, :without_archived, :with_deleted).with_locale.query
        end

        def self.process_content(utility_object:, raw_data:, locale:, options:)
          raise 'Update Attributes canceled (Last download(s) failed)!' unless utility_object.source_steps_successful?

          delete_deadline = eval(options.dig(:import, :last_successful_try)) if options.dig(:import, :last_successful_try).present? # rubocop:disable Security/Eval
          last_success = utility_object.last_successful_try
          if delete_deadline.present? && (last_success.blank? || last_success < delete_deadline)
            last_date = last_success.presence || 'never'
            delete_date = delete_deadline.presence || 'not specified'
            raise "No recent successful download detected! Last successful Download: #{last_date}, delete deadline: #{delete_date}"
          end

          I18n.with_locale(locale) do
            external_key_path = options.dig(:import, :external_key_path).split('.')

            raise "No external id found! Item:#{raw_data['Id']}, external_key_path: #{external_key_path}" if raw_data.dig(*external_key_path).blank?

            external_key = options.dig(:import, :external_key_prefix).present? ? options.dig(:import, :external_key_prefix) + raw_data.dig(*external_key_path).to_s : raw_data.dig(*external_key_path).to_s

            # #33550: match the thing via its primary sync instead of the dropped things columns.
            update_item = DataCycleCore::Thing.with_primary_external_origin(utility_object.external_source.id, external_key).first

            return if update_item.nil?

            update_hash = {}

            options.dig(:import, :attributes).each do |attribute|
              next unless update_item.respond_to?(attribute[:key]&.to_s)

              value = load_value_for_attribute(attribute)

              if attribute[:key] == 'universal_classifications' || attribute[:type] == 'classification'
                delete = attribute[:delete] || false
                update = false
                old_value = if attribute[:key] == 'universal_classifications'
                              update_item.universal_classifications.pluck(:id)
                            else
                              update_item.send(attribute[:key]).pluck(:id)
                            end
                if delete && old_value.include?(*value)
                  new_value = old_value - value
                  update = true
                elsif !delete && old_value.exclude?(*value)
                  new_value = old_value + value
                  update = true
                end
                update_hash[attribute[:key]] = new_value if update
              elsif value.present?
                update_hash[attribute[:key]] = value
              end
            end

            update_item.set_data_hash(prevent_history: false, data_hash: update_hash) if update_hash.present?
          end
        end

        def self.load_value_for_attribute(attribute)
          case attribute[:type]
          when 'classification'
            DataCycleCore::Concept.includes(:concept_scheme).where(internal_name: attribute[:value], concept_scheme: { name: attribute[:tree_label] }).limit(1).pluck(:id)
          when 'float'
            attribute[:value].to_f
          when 'integer'
            attribute[:value].to_i
          when 'string'
            attribute[:value].to_s
          end
        end
      end
    end
  end
end
