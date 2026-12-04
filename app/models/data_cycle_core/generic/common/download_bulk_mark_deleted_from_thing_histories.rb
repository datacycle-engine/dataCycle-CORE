# frozen_string_literal: true

module DataCycleCore
  module Generic
    module Common
      module DownloadBulkMarkDeletedFromThingHistories
        def self.download_content(utility_object:, options:)
          utility_object.mode = :full
          options[:mode] = 'full'

          DataCycleCore::Generic::Common::DownloadFunctions.bulk_mark_deleted(
            download_object: utility_object,
            iterator: method(:load_contents).to_proc,
            options:,
            iterate_credentials: false
          )
        end

        def self.load_contents(download_object:, **)
          # #33550: a live Thing's primary origin is the is_primary external_system_syncs row now
          # (thing_histories keeps its snapshot columns).
          live_origin = DataCycleCore::ExternalSystemSync.primary
            .where('external_system_syncs.external_system_id = thing_histories.external_source_id')
            .where('external_system_syncs.external_key = thing_histories.external_key')
            .select(1)

          DataCycleCore::Thing::History
            .where(external_source_id: download_object.external_source.id)
            .where.not(deleted_at: nil)
            .where.not(deleted_by: nil)
            .where.not(live_origin.arel.exists)
            .pluck(:external_key)
        end
      end
    end
  end
end
