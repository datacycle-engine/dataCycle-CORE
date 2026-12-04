# frozen_string_literal: true

require 'rake_helpers/time_helper'
require 'rake_helpers/parallel_helper'
require 'rake_helpers/content_helper'

namespace :dc do
  namespace :update_data do
    desc 'update all computed attributes, optionally only for the contents one external system imported'
    task :computed_attributes, [:templates_or_collection_id, :webhooks, :computed_name, :dry_run, :external_system] => [:environment] do |_, args|
      dry_run = args.dry_run.to_s == 'true'
      prevent_webhooks = args.webhooks.to_s == 'false'
      templates_or_collection_id = args.templates_or_collection_id.to_s
        .then { |t| t.present? && t != 'false' ? t.split('|') : false }
      computed_names = args.computed_name.to_s.then { |c| c.present? && c != 'false' ? c.split('|') : false }
      abort('missing computed_name argument!') if computed_names == false
      external_system = args.external_system.to_s.then { |s| s.presence unless s == 'false' }
      scope = ContentHelper.backfill_scope(templates_or_collection_id:, external_system:)
      selected_things = scope.things

      puts "ATTRIBUTES TO UPDATE: #{computed_names.join(', ')}#{" (external system: #{external_system})" if external_system}"

      scope.thing_templates.find_each do |thing_template|
        template = DataCycleCore::Thing.new(thing_template:)
        next if template.computed_property_names.blank?

        computed_keys = computed_names.intersection(template.computed_property_names)
        next if computed_keys.blank?

        items = selected_things.where(template_name: template.template_name)
        progressbar = ProgressBar.create(total: items.size, title: template.template_name)

        items.find_in_batches.with_index do |batch, index|
          pid = Process.fork do
            progressbar.progress = index * 1000

            batch.each do |item|
              next progressbar.increment if dry_run

              item.prevent_webhooks = true if prevent_webhooks
              item.update_computed_values(keys: computed_keys)
            rescue StandardError => e
              puts "Error: #{e.message}\n#{e.backtrace.first(10).join("\n")}"
            ensure
              progressbar.increment
            end
          end

          Process.waitpid(pid)
        end
      end

      if dry_run
        puts 'Dry run: no database changes made'
        exit(-1)
      end
    end

    desc 'add default values for all attributes'
    task :add_defaults, [:template_name_or_collection_id, :webhooks, :default_value_names, :imported, :thread_pool_size] => [:environment] do |_, args|
      template_names_or_collection_id = args.fetch(:template_name_or_collection_id, false).to_s.then { |t| t.present? && t != 'false' ? t.split('|') : false }
      default_value_names = args.fetch(:default_value_names, false).to_s.then { |c| c.present? && c != 'false' ? c.split('|') : false }.freeze
      thread_pool_size = [args.thread_pool_size&.to_i, DataCycleCore::WorkerPool.default_num_workers - 1].compact.min
      queue = DataCycleCore::WorkerPool.new(thread_pool_size)
      scope = ContentHelper.backfill_scope(templates_or_collection_id: template_names_or_collection_id)
      selected_thing_templates = scope.thing_templates
      selected_things = scope.things

      puts "ATTRIBUTES TO UPDATE: #{default_value_names.present? ? default_value_names.join(', ') : 'all'}, THREADS: #{thread_pool_size}"

      selected_thing_templates.find_each do |thing_template|
        template = DataCycleCore::Thing.new(thing_template:)
        next if template.default_value_property_names.blank?
        next if default_value_names.present? && default_value_names.any? && !default_value_names.intersect?(template.default_value_property_names)

        items = selected_things.where(template_name: template.template_name)
        items = items.without_primary_external_origin if args.imported&.to_s&.downcase == 'false'

        translated_properties = template.default_value_property_names.intersect?(template.translatable_property_names)
        progressbar = ProgressBar.create(total: items.size, title: template.template_name)

        update_proc = lambda { |item|
          data_hash = {}
          item.add_default_values(data_hash:, force: true, keys: default_value_names)
          item.set_data_hash(data_hash:)
        }

        items.find_in_batches.with_index do |batch, index|
          pid = Process.fork do
            progressbar.progress = index * 1000

            batch.each do |item|
              queue.append do
                item.prevent_webhooks = args.webhooks&.to_s&.downcase == 'false'

                if translated_properties
                  item.translated_locales.each do |locale|
                    I18n.with_locale(locale) { update_proc.call(item) }
                  end
                else
                  I18n.with_locale(item.first_available_locale) { update_proc.call(item) }
                end
              rescue StandardError => e
                puts "Error: #{e.message}\n#{e.backtrace.first(10).join("\n")}"
              ensure
                progressbar.increment
              end
            end

            queue.wait!
          end

          Process.waitpid(pid)
        end
      end
    end

    desc 'update computed attributes for new custom previewer config'
    task :computed_for_previewer, [:template_names, :webhooks] => [:environment] do |_, args|
      abort('DataCycleCore::Feature::CustomAssetPreviewer: Feature is disabled!') unless DataCycleCore::Feature::CustomAssetPreviewer.enabled?

      webhooks = args.webhooks.to_s != 'false'
      template_names = args.template_names.to_s.then { |t| t.presence&.split('|') }

      DataCycleCore::Feature::CustomAssetPreviewer.update_computed_for_templates(template_names:, webhooks:)

      puts AmazingPrint::Colors.green("[DONE] Updated computed previewer attributes for templates: #{template_names&.join(', ') || 'all'}")
    end

    desc 'add missing slugs'
    task add_missing_slugs: :environment do
      thing_translations = DataCycleCore::Thing::Translation
        .includes(:translated_model)
        .where(slug: [nil, ''])
        .where.not(translated_model: { content_type: 'embedded' })

      thing_translations.find_each do |thing_translation|
        content = thing_translation.translated_model
        slug_properties = content&.slug_property_names

        next if slug_properties.blank?

        # an aggregate's slug is computed and falls back to generate_slug itself (Utility::Compute::Slug)
        computed_slugs = slug_properties.intersection(content.computed_property_names)
        default_slugs = slug_properties - computed_slugs

        I18n.with_locale(thing_translation.locale) do
          content.update_computed_values_for_locale(keys: computed_slugs, locale: thing_translation.locale) if computed_slugs.present?
          next if default_slugs.blank?

          data_hash = {}
          content.add_default_values(data_hash:, force: true, keys: default_slugs)
          content.set_data_hash(data_hash:)
        end
      end
    end
  end
end
