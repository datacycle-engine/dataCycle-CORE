# frozen_string_literal: true

namespace :dc do
  namespace :features do
    desc 'validate template definitions'
    task validate: :environment do
      puts "validating enabled features\n"

      missing_features = []
      missing_endpoints = []
      invalid_settings = []

      DataCycleCore.features.each do |key, value|
        next if value['only_config']
        next unless value['enabled']

        feature = DataCycleCore::Feature[key]
        missing_features << key unless feature

        # nothing loads an endpoint before its first call, so a class that is gone fails only then
        endpoint = value['endpoint']
        missing_endpoints << "#{key} (#{endpoint})" if endpoint.is_a?(String) && endpoint.safe_constantize.nil?

        invalid_settings.concat(feature.configuration_errors.map { |message| "#{key}: #{message}" }) if feature
      end

      puts(AmazingPrint::Colors.red("[✘] ... missing enabled features: #{missing_features.join(', ')}")) if missing_features.any?
      puts(AmazingPrint::Colors.red("[✘] ... missing endpoints: #{missing_endpoints.join(', ')}")) if missing_endpoints.any?
      puts(AmazingPrint::Colors.red("[✘] ... invalid settings: #{invalid_settings.join(', ')}")) if invalid_settings.any?
      exit(-1) if missing_features.any? || missing_endpoints.any? || invalid_settings.any?

      puts(AmazingPrint::Colors.green('[✔] ... looks good 🚀'))
    end

    # Which of the two fulltext implementations runs is a feature flag, but the indexes each one
    # needs are schema. db/seeds.rb reconciles them on setup; nothing does when the flag flips
    # afterwards, so run this after changing :ts_query_fulltext_search -- in either direction.
    desc 'drop or restore the searches indexes only legacy_fulltext_search can use, to match ts_query_fulltext_search'
    task sync_fulltext_indexes: :environment do
      enabled = DataCycleCore::Feature::TsQueryFulltextSearch.enabled?
      puts ":ts_query_fulltext_search is #{enabled ? 'enabled' : 'disabled'}, so the legacy indexes should be #{enabled ? 'absent' : 'present'}"

      changed = DataCycleCore::Feature::TsQueryFulltextSearch.reconcile_legacy_indexes!

      if changed.blank?
        puts(AmazingPrint::Colors.green('[✔] ... nothing to do'))
      else
        changed.each { |name, action| puts(AmazingPrint::Colors.green("[✔] ... #{action} #{name}")) }
      end
    end

    # DataCycleCore::Feature::LocaleInheritance only reacts to saves, so contents that already
    # existed when it was enabled -- or whose reference gained its locales before that -- keep the
    # locales they had. Run this once after enabling it.
    desc 'create the inherited translations missing on contents opting into locale_inheritance'
    task inherit_locales: :environment do
      unless DataCycleCore::Feature::LocaleInheritance.enabled?
        puts(AmazingPrint::Colors.red('[✘] ... locale_inheritance is not enabled'))
        exit(-1)
      end

      template_names = DataCycleCore::Feature::LocaleInheritance.inheriting_properties.keys
      things = DataCycleCore::Thing.where(template_name: template_names).without_embedded

      puts "Processing #{things.count} contents (#{template_names.join(', ')})"

      things.find_each do |thing|
        locales_before = thing.translated_locales
        thing.inherit_missing_locales

        print(thing.reload.translated_locales == locales_before ? '~' : '.')
      end

      puts "\nProcessed contents"
    end
  end
end
