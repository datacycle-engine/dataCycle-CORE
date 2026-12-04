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

            # #33550: the primary origin lives in external_system_syncs now. Resolve the matching primary
            # syncs first, then load the things by id (external_key comes from the sync, not things).
            primary_syncs = DataCycleCore::ExternalSystemSync.primary.where(
              external_system_id: utility_object.external_source.id,
              external_key: external_keys
            )
            contents = DataCycleCore::Thing.where(id: primary_syncs.select(:syncable_id))
            template_names = Array.wrap(options.dig(:import, :template_name))
            invalidate_related_cache = DataCycleCore::Generic::ImportObject.invalidate_related_cache?(utility_object.step_config(options[:import]))

            # a key whose content has a template this step skips keeps its syncs
            skipped_keys = template_names.present? ? primary_syncs.where(syncable_id: contents.where.not(template_name: template_names).select(:id)).pluck(:external_key) : []
            # and so does a key the source still delivers in another locale
            delivered_locales = raw_data.to_h { |data| [external_keys_of([data], locale, options).first, delivered_locales_of(data.dump)] }.compact_blank
            delivered_keys = delivered_locales.keys
            # a key the source delivers in no locale goes in this phase with every locale the step runs
            # and the source marked, so its content goes in one call and is counted once
            marked_locales = raw_data.to_h { |data| [external_keys_of([data], locale, options).first, marked_locales_of(data.dump).intersection(utility_object.locales)] }
            contents = contents.where(template_name: template_names) if template_names.present?
            DataCycleCore::Generic::Common::ImportFunctions.remove_syncs_of_deleted_keys(keys: external_keys - skipped_keys - delivered_keys, handled: contents.select(:id), utility_object:, invalidate_related_cache:)

            linked_template_names = Array.wrap(options.dig(:import, :linked_template_name))
            destroy_args = { save_history: true, destroy_linked: { template_names: linked_template_names } }
            count = contents.count

            contents.find_each do |content|
              marked = [I18n.locale]
              marked |= marked_locales.fetch(content.external_key, []) if delivered_keys.exclude?(content.external_key)
              locales = locales_to_destroy(content, marked, delivered: delivered_locales.fetch(content.external_key, []))
              next if locales.empty?

              whole_content = (content.available_locales - locales).empty?
              if options.dig(:import, :delete_all_duplicates)
                # a surviving translation keeps the content findable for the other system's import;
                # #33550: not the primary origin, an import sync itself, which the history of the destroy reads
                content.external_system_syncs.import.where(is_primary: false).delete_all if whole_content
              elsif (whole_content || delivered_keys.exclude?(content.external_key)) && content.hand_over_to_another_importer(invalidate_related_cache:)
                # a content the source delivers in no locale goes over before its first translation does,
                # so it keeps all of them (#53225)
                next
              end

              template_name = content.template_name
              if whole_content
                # in one go, so the deleted version in the history keeps every translation for
                # dc:restore:contents:from_ids, and the embedded contents of every locale go along
                content.destroy(**destroy_args)
              else
                locales.each { |destroy_locale| I18n.with_locale(destroy_locale) { content.destroy(**destroy_args, destroy_locale: true) } }
              end
              # #destroy returns self either way, so the outcome is the one decided above
              DataCycleCore::Generic::Common::ImportCounters.instrument(whole_content ? :deleted : :kept, utility_object:, template_name:)
            end

            count # the number of contents the markers matched, the phase total of the log
          end
        end

        # The translations the delete markers in +marked+ take along: those locales' own and every one the
        # GeneratedTranslation feature generated from them or from one of those, which would otherwise
        # outlive their source, also when the source went in an earlier run (#50280). A generated
        # translation the editors took over (generated_translation unticked) stays, and so does one the
        # source still delivers, as an import that writes a generated locale keeps the flag (#52368).
        # Without the feature, which core does not depend on, it is the marked locales alone.
        # The source is read from the stored translation, as the feature reads the flag: a template
        # opted out of the feature no longer declares generated_translation_source.
        # @param marked [Array<Symbol>] the marked locales this phase destroys
        # @param delivered [Array<Symbol>] the locales the source still delivers the content's key in
        # @return [Array<Symbol>] the content's locales to destroy
        def self.locales_to_destroy(content, marked, delivered: [])
          sources = (Array.wrap(content.try(:generated_translation_locales)) - delivered).index_with do |generated_locale|
            content.translations.in_locale(generated_locale)&.content&.dig('generated_translation_source')&.to_sym
          end
          locales = marked.map(&:to_sym)
          loop do
            generated = sources.filter_map { |generated_locale, source| generated_locale if locales.include?(source) } - locales
            break if generated.empty?

            locales.unshift(*generated)
          end

          locales.intersection(content.available_locales)
        end

        # @return [Array<String>] the external keys of the raw items in that locale, with the step's prefix
        def self.external_keys_of(raw_data, locale, options)
          external_key_path = options.dig(:import, :external_key_path).split('.')
          external_keys = raw_data.filter_map { |data| data.dump[locale]&.dig(*external_key_path) }
          external_keys.map! { |key| [options.dig(:import, :external_key_prefix), key].join } if options.dig(:import, :external_key_prefix)
          external_keys
        end

        # The locales the source still delivers a raw item in. The import of such a locale finds the
        # contents by the syncs of its key, so they stay when the source drops only a translation.
        # @param dump [Hash] the raw item's dump, which ImportData#delete_data projects to every locale's
        #   delete marker
        # @return [Array<Symbol>]
        def self.delivered_locales_of(dump)
          return [] if dump.key?('deleted_at')

          dump.filter_map { |data_locale, translation| data_locale.to_sym if translation.is_a?(Hash) && !translation.key?('deleted_at') }
        end

        # The locales the source marked deleted in a raw item, every one once the whole item is marked.
        # @param dump [Hash] the raw item's dump, see #delivered_locales_of
        # @return [Array<Symbol>]
        def self.marked_locales_of(dump)
          dump.filter_map { |data_locale, translation| data_locale.to_sym if translation.is_a?(Hash) && (dump.key?('deleted_at') || translation.key?('deleted_at')) }
        end
      end
    end
  end
end
