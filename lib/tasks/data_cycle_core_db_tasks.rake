# frozen_string_literal: true

require 'rake_helpers/db_helper'
require 'rake_helpers/time_helper'

DATABASE_DUMP_TABLE_GROUPS = {
  jobs: ['delayed_jobs', 'solid_queue*'],
  subscriptions: ['subscriptions'],
  histories: ['*histories', '*history_translations', 'thing_history_links'],
  activities: ['activities'],
  caches: ['*caches']
}.freeze

DATABASE_DUMP_EXCLUDES = {
  'review' => [:jobs, :subscriptions, :histories, :activities, :caches],
  'caches' => [:jobs, :subscriptions, :histories, :activities],
  'activities' => [:jobs, :subscriptions, :histories, :caches],
  'jobs' => [:subscriptions, :histories, :activities, :caches],
  'full' => [:jobs, :subscriptions]
}.transform_values { |groups| DATABASE_DUMP_TABLE_GROUPS.fetch_values(*groups).flatten }.freeze

namespace :data_cycle_core do
  namespace :db do
    desc 'Dumps the database to backups (mode = review|caches|activities|jobs|full, max_age_hours = skip if a dump is younger)'
    task :dump, [:backup_name, :format, :mode, :max_age_hours] => [:environment] do |_, args|
      Rake::Task['db:dump'].invoke(*args)
      Rake::Task['db:dump'].reenable
    end

    namespace :dump do
      desc 'Dumps a specific table to backups'
      task :table, [:table, :backup_name, :format] => [:environment] do |_, args|
        table_name = args[:table]

        if table_name.present?
          dump_fmt   = DbHelper.ensure_format(args[:format])
          dump_sfx   = DbHelper.suffix_for_format(dump_fmt)
          backup_dir = DbHelper.backup_directory(Rails.env, create: true)

          full_path = if args[:backup_name].nil?
                        "#{backup_dir}/#{Time.zone.now.strftime('%Y%m%d%H%M%S')}_#{DbHelper.database_config['database']}.#{table_name.parameterize.underscore}.#{dump_sfx}"
                      else
                        "#{backup_dir}/#{args[:backup_name]}.#{dump_sfx}"
                      end
          cmd = "pg_dump -F #{dump_fmt} -v -O --dbname='#{DbHelper.connection_url}' -t '#{table_name}' -f '#{full_path}'"

          DbHelper.run_pg_command(cmd, exception: true)
          puts ''
          puts "Dumped to file: #{full_path}"
          puts ''
        else
          puts 'Please specify a table name'
        end
      end
    end

    desc 'Clean up database backups'
    task clean_up_dumps: :environment do
      max_files = 5
      backup_dir = DbHelper.backup_directory(Rails.env)
      files = DbHelper.dump_files(backup_dir)
      puts "checking directory: #{backup_dir}"

      if files.size > max_files
        puts 'deleting files'
        files.drop(max_files).each { |file| FileUtils.rm_rf(file) }
      else
        puts "nothing to delete - file count: #{files.size}"
      end

      # a dump killed mid-run (a cancelled deploy job) keeps its full size under the hidden
      # name it never got renamed out of, and no later run reuses that timestamp
      Dir.glob("#{backup_dir}/.in_progress_*").each { |file| FileUtils.rm_rf(file) }

      puts 'backup dir does not exists' unless system "cd #{backup_dir} && du -hs --time *"
    end

    desc 'Show the existing database backups'
    task dumps: :environment do
      Rake::Task['db:dumps'].invoke
      Rake::Task['db:dumps'].reenable
    end

    desc 'Restores the database from a backup using PATTERN'
    task :restore, [:pattern] => [:environment] do |_, args|
      Rake::Task['db:restore'].invoke(*args)
      Rake::Task['db:restore'].reenable
    end

    desc 'remove all active database connections'
    task clear_connections: :environment do
      Rake::Task['db:clear_connections'].invoke
      Rake::Task['db:clear_connections'].reenable
    end

    desc 'reset database, import templates, classifications, external_sources'
    task reset: :environment do
      ENV['RAILS_ENV'] ||= Rails.env
      puts "Environment: #{ENV['RAILS_ENV']}"

      begin
        Rake::Task['data_cycle_core:db:clear_connections'].invoke
        Rake::Task['db:drop'].invoke
      rescue ActiveRecord::NoDatabaseError
        puts 'No Database to drop, proceeding...'
      end

      Rake::Task['db:create'].invoke
      Rake::Task['db:migrate'].invoke
      Rake::Task['db:seed'].invoke
      Rake::Task['dc:update:configs'].invoke
      puts 'Reset Complete...'
    end
  end
end
