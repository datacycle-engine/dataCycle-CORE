# frozen_string_literal: true

namespace :dc do
  namespace :sync do
    desc 'switch primary source for things from one external system to another, based on existing syncs'
    task :switch_primary_source, [:current_primary_source, :new_primary_source, :stored_filter] => :environment do |_, args|
      current_primary_source = DataCycleCore::ExternalSystem.where(id: args[:current_primary_source])
        .or(DataCycleCore::ExternalSystem.where(identifier: args[:current_primary_source]))
        .first
      new_primary_source = DataCycleCore::ExternalSystem.where(id: args[:new_primary_source])
        .or(DataCycleCore::ExternalSystem.where(identifier: args[:new_primary_source]))
        .first

      abort('Unkown or missing current primary source!') if current_primary_source.nil?
      abort('Unkown or missing new primary source!') if new_primary_source.nil?

      contents = DataCycleCore::Thing
        .joins(:external_source, :external_system_syncs)
        .where(external_source_id: current_primary_source.id, external_system_syncs: { external_system_id: new_primary_source.id })

      contents = contents.where(id: DataCycleCore::StoredFilter.find(args[:stored_filter]).apply.select(:id)) if args[:stored_filter]

      progressbar = ProgressBar.create(total: contents.size, title: 'MIGRATING')

      contents.map do |thing|
        unless thing.external_system_syncs.where(external_system_id: new_primary_source.id).one?
          progressbar.increment
          next
        end

        ActiveRecord::Base.transaction do
          DataCycleCore::ExternalSystemSync.create_or_find_by!(
            syncable_type: DataCycleCore::Thing,
            syncable_id: thing.id,
            external_system_id: current_primary_source.id,
            external_key: thing.external_key,
            sync_type: 'duplicate'
          )

          external_system_sync = thing.external_system_syncs.where(external_system_id: new_primary_source.id).first

          thing.update!(external_key: external_system_sync.external_key,
                        external_source_id: external_system_sync.external_system_id)

          external_system_sync.destroy!

          progressbar.increment
        end
      end
    end

    desc 'trigger webhooks for all things in collection not previously exported'
    task :trigger_webhooks, [:endpoint_id_or_slug, :external_system_id_or_slug, :force] => :environment do |_, args|
      abort('endpoint missing!') if args.endpoint_id_or_slug.blank?

      force = args.force.to_s == 'true'

      collection = DataCycleCore::Collection.by_id_or_slug(args.endpoint_id_or_slug).first
      abort('endpoint not found!') if collection.nil?

      external_system = DataCycleCore::ExternalSystem.find_unique_by_names_identifiers_or_ids!(args.external_system_id_or_slug)

      things = collection.things
      things = things.where.not(DataCycleCore::ExternalSystemSync.where(syncable_type: 'DataCycleCore::Thing', sync_type: 'export', external_system_id: external_system.id).where('external_system_syncs.syncable_id = things.id').select(1).arel.exists) unless force

      things.find_each do |thing|
        puts "Updating #{thing.try(:name)} (#{thing.id}) ..."

        thing.allowed_webhooks = [external_system.name]
        thing.synchronous_webhooks = true
        thing.execute_update_webhooks

        puts "Updating #{thing.try(:name)} (#{thing.id}) ... DONE"
      rescue StandardError => e
        puts "Failed to update #{thing.try(:name)} (#{thing.id}): #{e.message}"
      end
    end

    desc 'trigger all webhhooks, previously failed'
    task :update_failed, [:external_system_id_or_slug] => :environment do |_, args|
      external_system = DataCycleCore::ExternalSystem.find_unique_by_names_identifiers_or_ids!(args.external_system_id_or_slug)

      external_system_syncs = DataCycleCore::ExternalSystemSync.where(external_system_id: external_system.id, status: 'failure', sync_type: 'export')
      external_system_syncs.find_each do |item|
        thing = DataCycleCore::Thing.find(item.syncable_id)
        if thing.present?
          thing.allowed_webhooks = [external_system.name]
          thing.execute_update_webhooks
        end
      end
    end

    desc 'set all pending/waiting syncs to failed'
    task :reset_pending, [:external_system_id_or_slug] => :environment do |_, args|
      external_system = DataCycleCore::ExternalSystem.find_unique_by_names_identifiers_or_ids!(args.external_system_id_or_slug)

      DataCycleCore::ExternalSystemSync
        .where(external_system_id: external_system.id, status: 'pending')
        .find_each do |item|
          item.status = 'failure'
          data_hash = item.data
          data_hash.delete('job_id')
          data_hash['job_status'] = 'error'
          item.data = data_hash
          item.save
        end
    end

    desc 'send delete webhooks for exported things no longer contained in the endpoints of an external system'
    task :cleanup_exports, [:external_system_id_or_slug, :execute, :template_names] => :environment do |_, args|
      external_system = DataCycleCore::ExternalSystem.find_unique_by_names_identifiers_or_ids!(args.external_system_id_or_slug)
      execute = args.execute.to_s == 'true'
      cleanup = DataCycleCore::Export::StaleCleanup.new(
        external_system:,
        template_names: args.template_names.to_s.split('|').map(&:squish).compact_blank,
        execute:
      )

      begin
        total = cleanup.stale.count
      rescue DataCycleCore::Export::StaleCleanup::Error, DataCycleCore::Error::ExternalSystemDeactivatedError => e
        abort(e.message)
      end

      progressbar = ProgressBar.create(total:, title: execute ? 'Cleaning Export' : 'Dry Run')

      cleanup.call do |thing|
        puts "#{execute ? 'Deleting' : 'Would delete'} #{thing.template_name} #{thing.try(:name)} (#{thing.id})"
        progressbar.increment
      end

      puts "#{total} of #{cleanup.exported.count} exported contents are no longer contained in the endpoints of #{external_system.name}"
      puts 'Re-run with execute=true to send the delete webhooks.' unless execute
    end

    desc 'remove duplicate syncs that repeat the primary source or an import sync of their content, optionally only for the contents of a stored filter or watch list; ' \
         'a primary source deleting with Generic::Common::DeleteContents then destroys a content left without duplicate syncs instead of handing it over'
    task :cleanup_duplicates, [:collection_id_or_slug, :execute] => :environment do |_, args|
      execute = args.execute.to_s == 'true'
      syncs = DataCycleCore::ExternalSystemSync.redundant_duplicates.where(syncable_type: 'DataCycleCore::Thing')

      if args.collection_id_or_slug.present?
        collection = DataCycleCore::Collection.by_id_or_slug(args.collection_id_or_slug).first
        abort('collection not found!') if collection.nil?

        syncs = syncs.where(syncable_id: collection.things_nested.select(:id))
      end

      rows = syncs.pluck(:id, :syncable_id)
      thing_ids = rows.map(&:last).uniq

      puts "#{rows.size} duplicate syncs on #{thing_ids.size} contents repeat the primary source or an import sync"
      next if rows.empty?

      syncs.joins(:external_system).group('external_systems.name').order('external_systems.name').count.each { |name, count| puts "  #{name}: #{count}" }
      next puts('Re-run with execute=true to remove them.') unless execute

      removed = ActiveRecord::Base.transaction do
        # scoped again, so a duplicate stays if the import sync or primary source it repeats changed since the read
        count = DataCycleCore::ExternalSystemSync.redundant_duplicates.where(id: rows.map(&:first)).delete_all
        # the api identifier lists every sync, and parents embedding or linking a content cache it inline
        DataCycleCore::Thing.where(id: thing_ids).with_cached_related_contents.invalidate_all
        count
      end

      puts "Removed #{removed} duplicate syncs."
    end

    desc 'delete all syncs at the external system from a given filter'
    task :delete, [:external_system_id_or_slug] => :environment do |_, args|
      external_system = DataCycleCore::ExternalSystem.find_unique_by_names_identifiers_or_ids!(args.external_system_id_or_slug)

      delete_method = external_system.export_filter_method_name(:delete)

      delete_filter_ids = Array.wrap(external_system.export_config_by_method_name_and_filter_key(delete_method, 'endpoints'))
      abort('delete filter missing!') if delete_filter_ids.blank?

      things_to_delete = delete_filter_ids.flat_map { |id| DataCycleCore::StoredFilter.find(id).things }
      progressbar = ProgressBar.create(total: things_to_delete.count, title: 'Cleaning Export')

      things_to_delete.each do |thing|
        thing.allowed_webhooks = [external_system.name]
        thing.execute_delete_webhooks
        progressbar.increment
      end
    end
  end
end
