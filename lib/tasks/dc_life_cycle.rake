# frozen_string_literal: true

namespace :dc do
  namespace :life_cycle do
    desc 'archive all contents in endpoint'
    task :archive, [:endpoint] => :environment do |_, args|
      abort('Please provide an endpoint to archive') if args.endpoint.blank?

      collection = DataCycleCore::Collection.by_id_name_slug(args.endpoint).first
      abort("No collection found for endpoint: #{args.endpoint}") if collection.nil?

      things = collection.things
      queue = DataCycleCore::WorkerPool.new
      progressbar = ProgressBar.create(total: things.size, title: "Archiving with #{queue.num_workers} threads")

      things.find_each do |thing|
        queue.append do
          puts "archiving failed for ##{thing.id}" unless thing.try(:archive)
          progressbar.increment
        end
      end

      queue.wait!
    end

    # e.g. bundle exec rake "dc:life_cycle:sync[<collection id, slug or name>]"
    #      relations: bundle exec rake "dc:life_cycle:sync[<id>,,,,event_schedule,content_location]"
    #      (venues follow only with a venue relation: this argument or the life_cycle feature's sync: venue_relation)
    # dry run (nothing is written, candidates are logged and counted):
    #      bundle exec rake "dc:life_cycle:sync[<id>,,,,,,true]"
    desc 'Sync life-cycle for a collection: archive past contents, un-archive future ones, maintain venues'
    task :sync, [:endpoint_id_or_slug, :tree_label, :archive_name, :active_name, :event_schedule_relation, :venue_relation, :dry_run, :user_email] => :environment do |_, args|
      abort('endpoint_id_or_slug missing!') if args.endpoint_id_or_slug.blank?

      current_user = DataCycleCore::User.find_by(email: args.user_email) if args.user_email.present?
      abort("user not found: #{args.user_email}") if args.user_email.present? && current_user.nil?

      stats = DataCycleCore::LifeCycleSync.new(
        endpoint_id_or_slug: args.endpoint_id_or_slug,
        **{
          tree_label: args.tree_label.presence,
          archive_name: args.archive_name.presence,
          active_name: args.active_name.presence,
          event_schedule_relation: args.event_schedule_relation.presence,
          venue_relation: args.venue_relation.presence
        }.compact,
        dry_run: args.dry_run.to_s.casecmp('true').zero?,
        current_user:,
        logger: Rails.logger,
        verbose: true
      ).call

      puts "dc:life_cycle:sync done: #{stats.inspect}"
    end
  end
end
