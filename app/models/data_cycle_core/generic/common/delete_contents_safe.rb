# frozen_string_literal: true

module DataCycleCore
  module Generic
    module Common
      module DeleteContentsSafe
        def self.import_data(utility_object:, options:)
          DataCycleCore::Generic::Common::ImportFunctions.delete_data(
            utility_object: utility_object,
            iterator: method(:load_contents).to_proc,
            data_processor: method(:process_content).to_proc,
            options:
          )
        end

        def self.load_contents(filter_object:)
          filter_object.with_deleted.query
        end

        def self.process_content(utility_object:, raw_data:, locale:, options:)
          I18n.with_locale(locale) do
            external_keys = external_keys_of(raw_data, locale, options)

            contents = DataCycleCore::Thing.where(
              external_source_id: utility_object.external_source.id,
              external_key: external_keys
            )
            template_names = Array.wrap(options.dig(:import, :template_name))
            invalidate_related_cache = DataCycleCore::Generic::ImportObject.invalidate_related_cache?(utility_object.step_config(options[:import]))

            # a key whose content has a template this step skips keeps its syncs
            skipped_keys = template_names.present? ? contents.where.not(template_name: template_names).pluck(:external_key) : []
            # and so does a key the source still delivers in another locale
            delivered_keys = external_keys_of(raw_data.select { |data| delivered?(data.dump) }, locale, options)
            contents = contents.where(template_name: template_names) if template_names.present?
            DataCycleCore::Generic::Common::ImportFunctions.remove_syncs_of_deleted_keys(keys: external_keys - skipped_keys - delivered_keys, handled: contents.select(:id), utility_object:, invalidate_related_cache:)

            linked_template_names = Array.wrap(options.dig(:import, :linked_template_name))
            count = contents.count

            contents.find_each do |content|
              if content.available_locales.one? && content.available_locales.include?(I18n.locale)
                if options.dig(:import, :delete_all_duplicates)
                  content.external_system_syncs.import.delete_all
                elsif content.hand_over_to_another_importer(invalidate_related_cache:)
                  next
                end
              end

              template_name = content.template_name
              content.try(:destroy, save_history: true, destroy_linked: { template_names: linked_template_names }, destroy_locale: true) # delete only a particular translation!
              # counts what the step hands to destroy -- #destroy returns self either way, so it is no success signal
              DataCycleCore::Generic::Common::ImportCounters.instrument(:deleted, utility_object:, template_name:)
            end

            count # return the number of deleted contents
          end
        end

        # @return [Array<String>] the external keys of the raw items in that locale, with the step's prefix
        def self.external_keys_of(raw_data, locale, options)
          external_key_path = options.dig(:import, :external_key_path).split('.')
          external_keys = raw_data.filter_map { |data| data.dump[locale]&.dig(*external_key_path) }
          external_keys.map! { |key| [options.dig(:import, :external_key_prefix), key].join } if options.dig(:import, :external_key_prefix)
          external_keys
        end

        # Whether the source still delivers a raw item in some locale. The import of that locale finds
        # the contents by the syncs of its key, so they stay when the source drops only a translation.
        # @param dump [Hash] the raw item's dump, which ImportData#delete_data projects to every locale's
        #   delete marker
        def self.delivered?(dump)
          !dump.key?('deleted_at') && dump.values.any? { |translation| translation.is_a?(Hash) && !translation.key?('deleted_at') }
        end
      end
    end
  end
end
