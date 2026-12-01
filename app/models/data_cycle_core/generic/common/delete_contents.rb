# frozen_string_literal: true

module DataCycleCore
  module Generic
    module Common
      module DeleteContents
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
          raise 'Delete canceled (Last download(s) failed)!' unless utility_object.source_steps_successful?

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

            external_key = [options.dig(:import, :external_key_prefix), raw_data.dig(*external_key_path)].compact_blank.join

            content = DataCycleCore::Thing.find_by(
              external_source_id: utility_object.external_source.id,
              external_key:
            )
            invalidate_related_cache = DataCycleCore::Generic::ImportObject.invalidate_related_cache?(utility_object.step_config(options[:import]))

            DataCycleCore::Generic::Common::ImportFunctions.remove_syncs_of_deleted_keys(keys: external_key, handled: content&.id, utility_object:, invalidate_related_cache:)

            # delete_all_duplicates skips the handover, as in DeleteContentsSafe
            if content && (options.dig(:import, :delete_all_duplicates) || !content.hand_over_to_another_importer(invalidate_related_cache:))
              template_name = content.template_name
              content.try(:destroy_content, save_history: true, destroy_linked: true)
              DataCycleCore::Generic::Common::ImportCounters.instrument(:deleted, utility_object:, template_name:)
            end
          end
        end
      end
    end
  end
end
