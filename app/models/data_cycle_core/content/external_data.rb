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

      def external_system_sync_by_system(external_system:, sync_type: 'export', external_key: nil, use_key: false)
        attr_hash = { external_system_id: external_system.id }
        attr_hash[:external_key] = external_key if use_key && external_key.present?

        external_sync =
          external_system_syncs.find_by(**attr_hash, sync_type:) ||
          external_system_syncs.find_by(**attr_hash) ||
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

      def external_source_to_external_system_syncs(sync_type = ExternalSystemSync::SYNC_TYPES[:import])
        return if external_source_id.nil?

        begin
          external_system_syncs.where(external_system_id: external_source_id, sync_type:, external_key: external_key || id).first_or_create do |sync|
            sync.status = 'success'
          end
        rescue ActiveRecord::RecordNotUnique
          nil
        end

        update_columns(external_key: nil, external_source_id: nil, cache_valid_since: Time.zone.now)

        # a flag this template does not carry is sliced away in set_data_hash, but not before
        # that call resets the deferred computed keys and warns 'no changes'
        data_hash = imported_flags { false }.select { |key, _| respond_to?(key) }

        set_data_hash(data_hash:, prevent_history: true) if data_hash.present?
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

      def view_all_external_data
        all_data = []

        if external_source_id.present? && external_key.present?
          all_data.push({
            external_system_id: external_source_id,
            external_identifier: DataCycleCore::ExternalSystem.cached_by_id(external_source_id)&.identifier,
            external_key:
          }.with_indifferent_access)
        end

        all_data.concat(external_system_syncs.to_external_data_hash)
      end

      def external_keys_by_system_id(external_system_id)
        return [] if external_system_id.blank?

        [
          (external_key if external_source_id == external_system_id),
          external_system_syncs.where(external_system_id:).pluck(:external_key)
        ].flatten.compact
      end

      # Makes the given connection the primary external system of this content and keeps the
      # previous one as a +duplicate+ connection.
      #
      # @param external_system_sync [DataCycleCore::ExternalSystemSync] a connection of this content
      def switch_primary_external_system(external_system_sync)
        transaction(joinable: false, requires_new: true) do
          add_external_system_data(external_source, { external_key: }, 'success', 'duplicate', external_key) if external_source_id.present? && external_key.present?

          if external_system_sync.external_key.present? && external_system_sync.external_system_id.present?
            update_columns(
              external_source_id: external_system_sync.external_system_id,
              external_key: external_system_sync.external_key,
              cache_valid_since: Time.zone.now
            )
            carry_external_source_to_embedded_contents

            external_system_sync.destroy
          end
        end
      end

      # Turns the primary external system of this content into a +duplicate+ connection: the content
      # is no longer owned by that system, but keeps its external key in that connection.
      #
      # The file behind +content_url+ is fetched first (download_external_asset): once demoted the
      # content is no longer imported, so a file the source system later deletes would leave it
      # broken (#50337). A download that fails raises before anything is demoted, so the caller can
      # report it and the content stays with its source.
      # @param user [DataCycleCore::User, nil] becomes the creator of the downloaded asset
      def demote_primary_external_system(user = nil)
        return if external_source_id.nil?

        download_external_asset(user&.id)
        external_source_to_external_system_syncs(ExternalSystemSync::SYNC_TYPES[:duplicate])
        carry_external_source_to_embedded_contents
      end

      def change_primary_system(new_external_system, new_external_key)
        external_system_syncs.detect { |s|
          s.external_system_id == new_external_system&.id &&
            s.external_key == new_external_key
        }&.mark_for_destruction

        if external_source_id.present? && external_system_syncs.none? do |s|
          s.external_system_id == external_source_id &&
          s.external_key == external_key &&
          s.sync_type == 'duplicate'
        end
          external_system_syncs.build(
            external_system_id: external_source_id,
            external_key: external_key,
            sync_type: 'duplicate',
            status: 'success'
          )
        end

        self.external_key = new_external_key
        self.external_source_id = new_external_system&.id
      end

      private

      # The embedded contents follow the primary external system of this content right away, on a
      # promote and on a demote, as they do whenever it saves them (Content::DataHash#upsert_content).
      # A push only writes embedded contents of its own system, so with them left behind it would treat
      # each one addressed by external key as new and reject one addressed by id after a promote, and
      # could still write them after a demote, while the editors own the content. They keep their
      # external key, which the push after a promote back addresses them by.
      # Only one whose key the new system already uses for another content stays behind (e.g. after a
      # push recreated that module while the page was demoted), since
      # index_things_on_external_source_id_and_external_key would reject the whole switch.
      def carry_external_source_to_embedded_contents
        embedded_contents
          .where.not('EXISTS (SELECT 1 FROM things t WHERE t.external_key = things.external_key AND t.external_source_id = ?)', external_source_id)
          .update_all(external_source_id:, cache_valid_since:)
      end
    end
  end
end
