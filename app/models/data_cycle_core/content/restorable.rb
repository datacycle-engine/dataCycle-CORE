# frozen_string_literal: true

module DataCycleCore
  module Content
    module Restorable
      def restore
        self.class.transaction(joinable: false, requires_new: true) do
          update_columns(deleted_at: nil, deleted_by: nil)

          content = restore_content
          restore_concept_contents
          restore_content_contents
          restore_schedules
          restore_geometries
          restore_embedding_histories
          restore_content_collection_links

          content.search_languages(true)
        end
      end

      # Saves the data of this version as the content's current one. A computed embedded attribute is
      # left to its compute, which links the blocks again from the restored parameters: the links of
      # the version may name blocks another content holds -- an aggregate's name those of the
      # contents it aggregates -- which the save may neither take up again nor write over
      # (Content::EmbeddedReferenceGuard).
      #
      # @param current_user [DataCycleCore::User, nil] whose ui locale the restored version is named in
      # @return [Boolean] whether the content saved the data
      def restore_version(current_user: nil)
        I18n.with_locale(first_available_locale) do
          history_hash = get_data_hash.except(*thing.computed_property_names.intersection(thing.embedded_property_names))
          history_date = updated_at&.in_time_zone
          ui_locale = current_user&.ui_locale || DataCycleCore.ui_locales.first
          history_date_string = I18n.l(history_date, locale: ui_locale, format: :history) if history_date.present?

          thing.set_data_hash(data_hash: history_hash, version_name: I18n.t('history.restore.version.restored_version_name', locale: ui_locale, date: history_date_string))
        end
      end

      private

      def restore_content
        content = DataCycleCore::Thing.create!(attributes.slice(*DataCycleCore::Thing.column_names).merge(
                                                 'id' => thing_id,
                                                 'version_name' => I18n.t('history.restored', date: I18n.l(Time.zone.now, format: :edit)),
                                                 'created_at' => DataCycleCore::Thing::History.order(created_at: :asc).find_by(thing_id:)&.created_at,
                                                 'deleted_at' => nil,
                                                 'deleted_by' => nil
                                               ))

        # #33550: things no longer has external_source_id/external_key columns, so recreate the
        # primary origin as a sync from the history snapshot (thing_histories keeps the columns).
        if external_source_id.present?
          content.external_system_syncs.create!(
            external_system_id: external_source_id,
            external_key: external_key.presence,
            sync_type: DataCycleCore::ExternalSystemSync::PRIMARY_SYNC_TYPE,
            is_primary: true,
            status: 'success'
          )
        end

        translations.each do |translated_entry|
          DataCycleCore::Thing::Translation.create!(translated_entry.attributes.slice(*DataCycleCore::Thing::Translation.column_names.except('id')).merge('thing_id' => thing_id))
        end

        content
      end

      def restore_concept_contents
        concept_content_histories.where.not(concept_id: nil).find_each do |concept_content_history|
          DataCycleCore::ConceptContent.create!(concept_content_history.attributes.slice(*DataCycleCore::ConceptContent.column_names.except('id')).merge('content_data_id' => thing_id))
        rescue ActiveRecord::RecordNotUnique
          nil
        end
      end

      def restore_content_contents
        content_content_a_history.each do |cc_history|
          if cc_history.content_b_history_type == 'DataCycleCore::Thing::History' && cc_history.content_b_history.embedded?
            cc_history.content_b_history.restore
          elsif cc_history.content_b_history_type == 'DataCycleCore::Thing::History' && !cc_history.content_b_history&.thing.nil?
            DataCycleCore::ContentContent.create!(cc_history.attributes.slice(*DataCycleCore::ContentContent.column_names.except('id')).merge('content_a_id' => thing_id, 'content_b_id' => cc_history.content_b_history.thing_id))
          elsif cc_history.content_b_history_type == 'DataCycleCore::Thing'
            DataCycleCore::ContentContent.create!(cc_history.attributes.slice(*DataCycleCore::ContentContent.column_names.except('id')).merge('content_a_id' => thing_id, 'content_b_id' => cc_history.content_b_history_id))
          end
        rescue ActiveRecord::RecordNotUnique
          nil
        end

        content_content_b_history.each do |cc_history|
          next if cc_history.content_a_history&.thing.nil?

          DataCycleCore::ContentContent.create!(cc_history.attributes.slice(*DataCycleCore::ContentContent.column_names.except('id')).merge('content_a_id' => cc_history.content_a_history.thing_id, 'content_b_id' => thing_id))
        rescue ActiveRecord::RecordNotUnique
          nil
        end
      end

      def restore_schedules
        scheduled_history_data.each do |schedule_history|
          DataCycleCore::Schedule.create!(schedule_history.attributes.slice(*DataCycleCore::Schedule.column_names.except('id')).merge('thing_id' => thing_id))
        rescue ActiveRecord::RecordNotUnique
          nil
        end
      end

      def restore_geometries
        geometry_histories.each do |geometry_history|
          DataCycleCore::Geometry.create!(geometry_history.attributes.slice(*DataCycleCore::Geometry.column_names.except('id')).merge('thing_id' => thing_id))
        rescue ActiveRecord::RecordNotUnique
          nil
        end
      end

      def restore_content_collection_links
        content_collection_link_histories.each do |cclh|
          DataCycleCore::ContentCollectionLink.create!(cclh.attributes.slice(*DataCycleCore::ContentCollectionLink.column_names.except('id')).merge('thing_id' => thing_id))
        rescue ActiveRecord::RecordNotUnique
          nil
        end
      end

      def restore_embedding_histories
        embedding_histories.each do |embedding_history|
          DataCycleCore::Embedding.create!(embedding_history.attributes.slice(*DataCycleCore::Embedding.column_names.except('id')).merge('thing_id' => thing_id))
        rescue ActiveRecord::RecordNotUnique
          nil
        end
      end
    end
  end
end
