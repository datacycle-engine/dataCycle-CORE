# frozen_string_literal: true

module DataCycleCore
  module Content
    module ExternalData
      def add_external_system_data(external_system, data = nil, status = nil, sync_type = 'export', external_key = nil, use_key = true)
        external_data = external_system_sync_by_system(external_system:, sync_type:, external_key:, use_key:)

        attributes = { data:, status:, external_key: external_key.presence }.compact
        if status.in?(DataCycleCore::ExternalSystemSync::FAILURE_STATUSES)
          exception_data = DataCycleCore::ExternalSystemSync.exception_data_from(data)
          attributes[:exception_data] = exception_data if exception_data.present?
        elsif status == 'success'
          attributes[:exception_data] = nil # clear stale error, mirroring WebhookJob#success_external_sync
        end

        external_data.attributes = attributes
        external_data.save
        external_data
      end

      def remove_external_system_data(external_system, sync_type = 'export', external_key = nil)
        external_data = external_system_syncs.find_by(external_system_id: external_system.id, sync_type:, external_key:)
        external_data.update(data: nil)
      end

      # on destroy: remove orphaned external_system_sync links of linked children (and write their history)
      # for every external system this content was exported to that is configured to do so. The content's
      # own syncs are handled by the destroy cascade + history, so include_self is false here.
      def cleanup_linked_external_system_syncs
        DataCycleCore::ExternalSystem
          .where(id: external_system_syncs.export.select(:external_system_id))
          .find_each do |external_system|
            next unless external_system.remove_external_system_syncs_on_delete?

            DataCycleCore::Export::SyncCleanup.new(content: self, external_system:, include_self: false).call
          end
      end

      # Finds or creates this content's sync with external_system and gives it sync_type and
      # external_key: one of that type first, then one of any type, then a new one; use_key narrows
      # the first two to external_key. The primary origin is passed over (#33550): it is a sync of its
      # system too, and the first push to that system (WebhookJob#init_external_sync) would turn it
      # into the export sync, which a delete push's SyncCleanup then deletes.
      # @return [DataCycleCore::ExternalSystemSync, nil] nil when the update collides with another sync
      def external_system_sync_by_system(external_system:, sync_type: 'export', external_key: nil, use_key: false)
        attr_hash = { external_system_id: external_system.id }
        attr_hash[:external_key] = external_key if use_key && external_key.present?

        external_sync =
          external_system_syncs.find_by(**attr_hash, sync_type:, is_primary: false) ||
          external_system_syncs.find_by(**attr_hash, is_primary: false) ||
          external_system_syncs.create_or_find_by!(**attr_hash, external_key:, sync_type:)

        update_data = {}
        update_data[:external_key] = external_key if external_key.present?
        update_data[:sync_type] = sync_type
        external_sync.update!(**update_data)

        external_sync
      rescue ActiveRecord::RecordNotUnique
        nil
      end

      def external_system_data_all(external_system, sync_type = 'export', external_key = nil, use_key = true)
        if use_key
          external_system_syncs.find_by(external_system_id: external_system.id, sync_type:, external_key: external_key.presence)
        else
          external_system_syncs.find_by(external_system_id: external_system.id, sync_type:)
        end
      end

      def external_system_data(external_system, sync_type = 'export', external_key = nil, use_key = true)
        external_system_data_all(external_system, sync_type, external_key.presence, use_key)&.data
      end

      def external_system_data_with_key(external_system, sync_type = 'export', external_key = nil)
        external_system_syncs.find_by(external_system_id: external_system.id, sync_type:, external_key:)&.data
      end

      # Fetches the file behind +content_url+ into an asset of this content's own, so the content no
      # longer depends on the source system keeping that file.
      # @param user_id [String, nil] becomes the creator of the downloaded asset
      # @return [DataCycleCore::Asset, nil] nil when the template carries no asset property, the
      #   content already owns an asset or has no content_url to fetch from
      # @raise [ActiveRecord::RecordInvalid] when the asset cannot be built from the file or the
      #   content rejects it; set_data_hash only answers false, which would leave an orphaned asset
      # @raise [DataCycleCore::Error::Asset::RemoteFileDownloadError] when the file cannot be fetched
      def download_external_asset(user_id = nil)
        property_name = asset_property_names.first
        return if property_name.blank? || send(property_name).present?

        file_url = try(:content_url)
        return if file_url.blank?

        I18n.with_locale(first_available_locale) do
          asset = asset_class(property_name).create!(name: title, remote_file_url: file_url, creator_id: user_id)

          unless set_data_hash(data_hash: { property_name => asset.id, 'url' => nil }, prevent_history: true, update_search_all: false)
            asset.destroy
            raise ActiveRecord::RecordInvalid, self
          end

          asset
        end
      end

      # Raw, untransformed import data as stored in the external system's MongoDB.
      # `dc_mongo_collection` / `dc_mongo_key` are written onto the content during import
      # (see Generic::Common::ImportFunctionsDataHelper) and point at the document's
      # collection name and `external_id`. Returns the document's `seen_at`, `updated_at` and
      # `created_at` followed by its `dump` hash (raw data keyed by locale), or nil when nothing
      # is referenced/found.
      def mongo_raw_data
        collection_name = try(:dc_mongo_collection)
        key = try(:dc_mongo_key)

        return if external_source.blank? || collection_name.blank? || key.blank?

        document = external_source.query(collection_name) do |collection|
          collection.where(external_id: key).first
        end
        return if document.nil?

        { seen_at: document.seen_at, updated_at: document.updated_at, created_at: document.created_at, dump: document.dump }
      end

      # Drops dc_mongo_collection and dc_mongo_key from the metadata, without callbacks or a
      # cache_valid_since bump. After a change of the primary system, both keys would still name
      # the previous primary's document. The new primary's next import writes new ones.
      # @return [void]
      def clear_mongo_source
        return unless metadata&.keys&.intersect?(mongo_source_property_names)

        remove_metadata_keys(mongo_source_property_names)
        forget_mongo_source
      end

      def view_all_external_data
        # #33550: the primary origin is now a sync row (is_primary), so it is already included here.
        external_system_syncs.to_external_data_hash
      end

      def external_keys_by_system_id(external_system_id)
        return [] if external_system_id.blank?

        external_system_syncs.where(external_system_id:).pluck(:external_key).compact.uniq
      end

      private

      # Drops dc_mongo_collection and dc_mongo_key from this instance; writes nothing itself.
      def forget_mongo_source
        self.metadata = metadata&.except(*mongo_source_property_names)
        mongo_source_property_names.each { |name| forget_memoized_value(attibute_cache_key(name)) }
      end

      # Removes +keys+ from the stored metadata and from this instance's copy of it. The UPDATE
      # touches only +keys+, so values another process wrote in the meantime stay.
      # Afterwards that copy counts as saved, including changes to it that were not saved yet.
      def remove_metadata_keys(keys)
        DataCycleCore::Thing.where(id:).update_all(['metadata = metadata - ARRAY[?]', keys])
        self.metadata = metadata.except(*keys)
        clear_attribute_change(:metadata)
      end
    end
  end
end
