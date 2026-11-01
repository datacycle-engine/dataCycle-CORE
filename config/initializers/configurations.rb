# frozen_string_literal: true

DataCycleCore.load_configurations_for_file('*')

if Rails.env.development?
  config_for_reloader = Rails.configuration.file_watcher.new([], DataCycleCore.configuration_paths.to_h { |v| [v.to_s, 'yml'] }) do
    DataCycleCore.reset_configurations
    DataCycleCore.load_configurations_for_file('*')

    DataCycleCore.features.each_key do |feature|
      DataCycleCore::Feature[feature]&.reload
    end

    DataCycleCore::Abilities::PermissionsList.reload
  end

  # Rails reloads only when one of app.reloaders reports a change, and before_class_unload runs only
  # then: without this entry, a yml-only edit would wait for the next Ruby change to be read.
  Rails.application.reloaders << config_for_reloader

  Rails.application.reloader.before_class_unload do
    config_for_reloader.execute_if_updated
  end
end
