# frozen_string_literal: true

require 'test_helper'
require 'rake_helpers/translate_feature_upgrade_helper'

module DataCycleCore
  # [#52319] The shapes below are the ones the project checkouts use: the endpoint quoted and bare in
  # features.yml, and the permission subject as a scalar (data-cycle-wirtschaftskammer-vorarlberg's
  # user_groups.yml) and as a list item (v-cloud-montafon's super_admin.yml).
  class TranslateFeatureUpgradeHelperTest < DataCycleCore::TestCases::ActiveSupportTestCase
    def rename_configs(root)
      TranslateFeatureUpgradeHelper.rename_configs(Pathname.new(root))
    end

    def stale_files(root)
      root = Pathname.new(root)
      TranslateFeatureUpgradeHelper.stale_files(root).map { |path| path.relative_path_from(root).to_s }
    end

    def write(root, path, content)
      full = File.join(root, path)
      FileUtils.mkdir_p(File.dirname(full))
      File.write(full, content)
      full
    end

    def in_project(&)
      Dir.mktmpdir(&)
    end

    test 'moves the endpoint and the permission subject onto the gem, at any depth under config' do
      in_project do |root|
        features = write(root, 'config/configurations/features.yml', <<~YAML)
          :translate:
            :enabled: true
            :external_source: "DeeplTranslate"
            :endpoint: "DataCycleCore::Generic::DeeplTranslate::Endpoint"
        YAML
        staging = write(root, 'config/configurations/staging/features.yml', <<~YAML)
          :translate:
            :endpoint: DataCycleCore::Generic::DeeplTranslate::Endpoint
        YAML
        user_groups = write(root, 'config/configurations/permissions/user_groups.yml', <<~YAML)
          "Translate API":
            translate_feature_api:
              actions: api_translate_text
              segment: SubjectByConditions
              parameters: DataCycleCore::Feature::Translate
        YAML
        super_admin = write(root, 'config/configurations/permissions/roles/super_admin.yml', <<~YAML)
          translate_feature_api:
            parameters:
              - - DataCycleCore::Feature::Translate
                - Datacycle::Feature::Translate::Base
        YAML

        assert_equal [features, staging, user_groups, super_admin].sort, rename_configs(root).map(&:to_s).sort
        assert_includes File.read(features), ':endpoint: "Datacycle::Feature::Translate::Provider::Deepl::Endpoint"'
        assert_includes File.read(staging), ':endpoint: Datacycle::Feature::Translate::Provider::Deepl::Endpoint'
        assert_includes File.read(user_groups), 'parameters: Datacycle::Feature::Translate::Base'
        assert_not_includes File.read(super_admin), 'DataCycleCore::Feature::Translate'
      end
    end

    test 'leaves a config that names none of them byte for byte alone, and runs again as a no-op' do
      in_project do |root|
        untouched = write(root, 'config/configurations/features.yml', ":translated_data_link:\n  :module: DataCycleCore::Feature::TranslatedDataLink\n")
        renamed = write(root, 'config/configurations/features/translate.yml', ":endpoint: DataCycleCore::Generic::DeeplTranslate::Endpoint\n")

        rename_configs(root)

        assert_equal ":translated_data_link:\n  :module: DataCycleCore::Feature::TranslatedDataLink\n", File.read(untouched)
        assert_equal ":endpoint: Datacycle::Feature::Translate::Provider::Deepl::Endpoint\n", File.read(renamed)

        before = File.mtime(renamed)

        assert_empty rename_configs(root)
        assert_equal before, File.mtime(renamed), 'a second run rewrote a file it had already moved'
      end
    end

    test 'names the code it will not rewrite and what the gem has no counterpart for' do
      in_project do |root|
        write(root, 'app/jobs/translate_travel_warnings_job.rb', "DataCycleCore::Feature::Translate.translate_text({ 'text' => text })\n")
        write(root, 'app/jobs/clean_job.rb', "DataCycleCore::Feature['Translate']&.translate_text({ 'text' => text })\n")
        write(root, 'config/configurations/test/features.yml', ":endpoint: DataCycleCore::Generic::DeeplTranslate::DummyEndpoint\n")

        rename_configs(root)

        assert_equal ['app/jobs/translate_travel_warnings_job.rb', 'config/configurations/test/features.yml'], stale_files(root).sort
      end
    end
  end
end
