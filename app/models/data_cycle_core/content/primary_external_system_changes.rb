# frozen_string_literal: true

module DataCycleCore
  module Content
    # How the primary external system of a content changes - a promote of one of its syncs, a demote
    # to a duplicate, the handover to another importer, an import naming another system - and how its
    # embedded contents follow along. Thing only, as the primary origin is a Thing's
    # (Content::ExternalPrimarySync).
    module PrimaryExternalSystemChanges
      # Makes the primary origin an ordinary sync of +sync_type+, so the content counts as imported no
      # longer, and sets the imported flags its template carries to false.
      # @param sync_type [String] the sync_type the former primary sync takes
      def external_source_to_external_system_syncs(sync_type = ExternalSystemSync::SYNC_TYPES[:import])
        sync = primary_external_system_sync
        return if sync.nil?

        # #33550: demote the primary origin to an ordinary sync of the given type - the connection
        # stays, it is just no longer primary. A keyless origin takes this content's id as its key,
        # as the column-era demote gave it, so it can be promoted back. A sync of that type repeating
        # it would collide with index_external_system_syncs_on_unique_attributes, so it goes first (#2).
        sync.assign_attributes(is_primary: false, sync_type:, external_key: sync.external_key.presence || id)
        drop_conflicting_switch_syncs(sync, sync_type)
        sync.save!
        update_columns(cache_valid_since: Time.zone.now)
        clear_mongo_source

        # a flag this template does not carry is sliced away in set_data_hash, but not before
        # that call resets the deferred computed keys and warns 'no changes'
        data_hash = imported_flags { false }.select { |key, _| respond_to?(key) }

        set_data_hash(data_hash:, prevent_history: true) if data_hash.present?
      end

      # Makes the given connection the primary external system of this content and keeps the
      # previous one as a +duplicate+ connection. Switching onto the primary connection itself
      # changes nothing: the demote would go through this content's copy of that row, and the
      # promote through the given one would find nothing to save.
      #
      # @param external_system_sync [DataCycleCore::ExternalSystemSync] a connection of this content
      def switch_primary_external_system(external_system_sync)
        return if external_system_sync.is_primary?
        return if external_system_sync.external_key.blank? || external_system_sync.external_system_id.blank?

        transaction(joinable: false, requires_new: true) do
          # #33550: flip the primary flag rather than moving column data around. Demote the current
          # primary to a duplicate first (so the partial unique index never sees two primaries), then
          # promote the chosen sync. Before each sync_type change drop a redundant same-Thing sync that
          # would otherwise collide with index_external_system_syncs_on_unique_attributes (#2).
          if (old = primary_external_system_sync)
            drop_conflicting_switch_syncs(old, ExternalSystemSync::SYNC_TYPES[:duplicate])
            old.update!(is_primary: false, sync_type: ExternalSystemSync::SYNC_TYPES[:duplicate])
          end
          drop_conflicting_switch_syncs(external_system_sync, ExternalSystemSync::PRIMARY_SYNC_TYPE)
          external_system_sync.update!(is_primary: true, sync_type: ExternalSystemSync::PRIMARY_SYNC_TYPE)
          update_columns(cache_valid_since: Time.zone.now)
          # the promoted/demoted rows were changed by id (and external_system_sync may not be in the
          # loaded collection), so refresh it before anything reads external_source_id / external_key
          external_system_syncs.reset
          clear_mongo_source
          carry_external_source_to_embedded_contents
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

      # Makes another system that imports this content its primary, once the primary external system
      # no longer delivers it: the import sync synced last among the active imports wins. A duplicate
      # sync never qualifies, as nothing proves that its system imports the content (#46929). Neither
      # does the primary origin, an import sync itself since #33550.
      # An import sync whose key another content already holds is passed over, as its system's import
      # updates that content instead, and index_ess_on_primary_external_system_key would reject it. If
      # that leaves none, this content keeps its old primary and all its syncs.
      # The primary is part of the payload's identifier, so a handover refreshes and re-exports the
      # content as a save would. The update reaches every receiver but the system that deleted it.
      # @param invalidate_related_cache [Boolean] false when the import opts out, see #execute_update_webhooks
      # @return [Boolean] true when the content stays: it was handed over, or kept unchanged because
      #   other contents hold the keys of all import syncs that qualify. false when none qualifies, so
      #   the caller deletes it
      def hand_over_to_another_importer(invalidate_related_cache: true) # rubocop:disable Naming/PredicateMethod
        import_syncs = external_system_syncs.import
          .where(is_primary: false)
          .with_import_config
          .with_active_config
          .order(ExternalSystemSync.arel_table[:last_successful_sync_at].desc.nulls_last, updated_at: :desc).to_a
        return false if import_syncs.empty?

        import_sync = import_syncs.detect { |sync| !DataCycleCore::Thing.with_primary_external_origin(sync.external_system_id, sync.external_key).exists? }
        return true if import_sync.nil?

        deleted_by = external_source&.name
        # the old primary goes first: index_ess_on_syncable_primary allows one per content
        transaction do
          primary_external_system_sync&.destroy
          import_sync.update!(is_primary: true)
        end
        external_system_syncs.reset
        update_columns(cache_valid_since: Time.zone.now)
        clear_mongo_source
        # an import skips the system it came from, the handover the one that deleted the content
        self.webhook_source = deleted_by
        execute_update_webhooks(invalidate_related_cache:)
        true
      end

      # Stages +new_external_key+ under +new_external_system+ as the primary origin for the next save:
      # a sync of this content carrying it is promoted, and the current primary becomes a duplicate.
      # @param new_external_system [DataCycleCore::ExternalSystem, nil] nil leaves no primary origin
      # @param new_external_key [String, nil]
      def change_primary_system(new_external_system, new_external_key)
        old = primary_external_system_sync
        # reuse an existing (secondary) sync for the new origin if present; otherwise the reconcile hook
        # builds a fresh primary sync from the assignments below.
        target = external_system_syncs.detect do |s|
          !s.marked_for_destruction? && s.external_system_id == new_external_system&.id && s.external_key == new_external_key
        end

        # #33550: only stage the switch in-memory here. It is persisted when the content is saved -
        # ordered (demote before promote) and de-duplicated by #finalize_primary_external_system_switch! -
        # and flushed inside the importer's content-save transaction (see #create_or_update_content), so a
        # failed or rolled-back import leaves this Thing's primary origin untouched. Both the "new origin
        # already exists as a sync" and the "brand-new origin" cases now roll back together with the import.
        if target
          old.assign_attributes(is_primary: false, sync_type: ExternalSystemSync::SYNC_TYPES[:duplicate]) if old && old != target
          target.assign_attributes(is_primary: true, sync_type: ExternalSystemSync::PRIMARY_SYNC_TYPE)
        elsif old
          old.assign_attributes(is_primary: false, sync_type: ExternalSystemSync::SYNC_TYPES[:duplicate])
        end

        self.external_key = new_external_key
        self.external_source_id = new_external_system&.id
        # Content::DataHash#no_content_change? only fills a blank mongo source, so the old primary's one
        # goes with this switch. In memory only: a rolled back import keeps both. After a key switch in a
        # secondary-locale pass, the next primary-locale pass writes the new one (ImportLocaleFilter).
        forget_mongo_source
      end

      protected

      # Moves this embedded content's own key along with the primary external system of the content
      # embedding it (see #carry_external_source_to_embedded_contents), as the single external_key
      # column did before #33550: a demote (+external_system_id+ nil) moves the key of its primary
      # origin into local_key, the key of a content without a system, unless it holds one already;
      # a promote moves local_key back under the new system. One whose key the new system already
      # uses for another content stays where it is (e.g. after a push recreated that module while
      # the page was demoted), since index_ess_on_primary_external_system_key would reject the
      # whole switch.
      # @param external_system_id [String, nil] the new primary external system of the embedding content
      def follow_primary_external_system(external_system_id)
        sync = primary_external_system_sync
        return release_primary_external_origin(sync) if external_system_id.nil?
        return if sync&.external_system_id == external_system_id

        key = sync.nil? ? local_key : sync.external_key
        return if key.present? && DataCycleCore::Thing.with_primary_external_origin(external_system_id, key).exists?

        moves_local_key = sync.nil? && key.present?
        sync ||= external_system_syncs.build(external_key: key, sync_type: ExternalSystemSync::PRIMARY_SYNC_TYPE, is_primary: true, status: 'success')
        sync.external_system_id = external_system_id
        drop_conflicting_switch_syncs(sync, sync.sync_type)
        sync.save!
        update_columns(local_key: nil) if moves_local_key
      end

      private

      def release_primary_external_origin(sync)
        return if sync.nil?

        update_columns(local_key: sync.external_key) if local_key.blank? && sync.external_key.present?
        external_system_syncs.destroy(sync)
      end

      # The embedded contents follow the primary external system of this content right away, on a
      # promote and on a demote, as they do whenever it saves them (Content::DataHash#upsert_content).
      # A push only writes embedded contents of its own system, so with them left behind it would treat
      # each one addressed by external key as new and reject one addressed by id after a promote, and
      # could still write them after a demote, while the editors own the content. They keep their
      # external key (see #follow_primary_external_system), which the push after a promote back
      # addresses them by.
      #
      # A block another content holds as well keeps its system, with its own embedded contents, on a
      # demote and in Content::DataHash#upsert_content: it is that content's block too, and a push
      # links such a block, unless it is flagged reusable, only while it belongs to the push's system
      # (EmbeddedReferenceGuard#adoptable_embedded?). A demote of one page sharing the block would
      # otherwise lock it for every other page of that system (#53172). A promote takes it along
      # once all its other contents belong to the new system already, e.g. a module the editors
      # linked into a second handed-over page goes back with the last of the two; nothing else would
      # ever hand it back, and the push would answer every write to it with a 403.
      def carry_external_source_to_embedded_contents
        embedded = exclusive_embedded_contents(shared_within: external_source_id).includes(:external_system_syncs).to_a
        return if embedded.empty?

        embedded.each { |content| content.follow_primary_external_system(external_source_id) }
        DataCycleCore::Thing.where(id: embedded.map(&:id)).update_all(cache_valid_since:)
      end
    end
  end
end
