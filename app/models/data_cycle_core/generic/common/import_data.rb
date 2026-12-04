# frozen_string_literal: true

module DataCycleCore
  module Generic
    module Common
      module ImportData
        def delete_data(utility_object:, iterator:, data_processor:, options:)
          init_logging(utility_object) do |logging|
            utility_object.with_mongodb do
              each_locale(utility_object.locales) do |locale|
                step_label = utility_object.step_label(options.merge({ locales: [locale] }))

                begin
                  logging.phase_started(step_label)

                  utility_object.source_object.with(utility_object.source_type) do |mongo_item|
                    filter_object = Import::FilterObject.new(nil, locale, mongo_item, binding)
                      .with_deleted
                    filter_object = filter_object.with_deleted_since(utility_object.changed_from) if utility_object.changed_from.present?

                    iterate = filtered_items(iterator, locale, filter_object)
                    external_key_path = options.dig(:import, :external_key_path)
                    # the delete markers of every locale tell a step whether the source still delivers a key
                    delete_markers = ['dump.deleted_at', *I18n.available_locales.map { |other| "dump.#{other}.deleted_at" }]
                    iterate = iterate.only("dump.#{locale}.#{external_key_path}", *delete_markers) if external_key_path.present?

                    total = iterate.size
                    data = iterate.to_a
                    # Mongoid 9 no longer marks projected documents readonly, which turned `destroy`
                    # into a silent success — see ImportFunctions#import_bulk for the same guard
                    data.each(&:readonly!) if external_key_path.present?
                    start_time = Time.current

                    result = data_processor.call(utility_object: utility_object, raw_data: data, locale: locale, options: options)
                    total = result if result.is_a?(Numeric)
                    total = 0 if result.blank?

                    logging.phase_finished(step_label, total, Time.current - start_time)
                  rescue StandardError => e
                    logging.phase_failed(e, utility_object.external_source, step_label, utility_object.step_name, 'import_failed.datacycle', utility_object.credential_key)
                    raise
                  end
                end
              end
            end
          end
        end

        # Removes the duplicate and import syncs of keys the external source deleted, whichever content
        # they belong to, and refreshes the contents that lost one. Export and link syncs stay, and so
        # does a primary origin, an import sync itself since #33550: the step hands over or deletes its
        # content.
        # @param keys [String, Array<String>] the deleted external keys of utility_object.external_source
        # @param handled [String, ActiveRecord::Relation, nil] the contents the step deletes or hands over
        #   itself, left out of the refresh
        # @param invalidate_related_cache [Boolean] false when the import opts out, see #refresh_contents
        # @return [void]
        def remove_syncs_of_deleted_keys(keys:, handled:, utility_object:, invalidate_related_cache:)
          syncs = DataCycleCore::ExternalSystemSync.where(
            external_system_id: utility_object.external_source.id,
            sync_type: ['duplicate', 'import'],
            external_key: keys,
            syncable_type: 'DataCycleCore::Thing',
            is_primary: false
          )
          changed_ids = syncs.where.not(syncable_id: handled).pluck(:syncable_id)
          syncs.destroy_all
          refresh_contents(ids: changed_ids, utility_object:, invalidate_related_cache:)
        end

        # Refreshes and re-exports contents a delete step changed without saving them, as a save would.
        # Their own payload is always refreshed, the contents linking them only without the opt-out.
        # The update reaches every receiver but the system that deleted.
        # @param ids [Array<String>] the changed contents, e.g. those that lost a sync of a deleted key
        # @param invalidate_related_cache [Boolean] false when the import opts out, see
        #   Content::DataHash#execute_update_webhooks
        # @return [void]
        def refresh_contents(ids:, utility_object:, invalidate_related_cache:)
          return if ids.blank?

          contents = DataCycleCore::Thing.where(id: ids)
          # the fan-out's walk covers them whenever it invalidates
          contents.invalidate_all unless invalidate_related_cache
          DataCycleCore::Content::RelatedWebhooks.fan_out(
            contents,
            invalidate_related_cache:,
            system_names: Array.wrap(DataCycleCore.webhooks) - [utility_object.external_source.name]
          )
        end
      end
    end
  end
end
