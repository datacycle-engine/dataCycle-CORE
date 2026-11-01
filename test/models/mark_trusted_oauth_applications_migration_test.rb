# frozen_string_literal: true

require 'test_helper'
require DataCycleCore::Engine.root.join('db', 'data_migrate', '20261008120100_mark_trusted_oauth_applications')

module DataCycleCore
  class MarkTrustedOauthApplicationsMigrationTest < DataCycleCore::TestCases::ActiveSupportTestCase
    UIDS = ['environment-listed-uid', 'grafana-uid', 'ki-plattform-uid', 'listed-uid', 'unlisted-uid'].freeze

    setup do
      @original_env = ['GRAFANA_OAUTH_CLIENT_ID', 'KI_PLATTFORM_OAUTH_CLIENT_ID'].index_with { |key| ENV.fetch(key, nil) }
      ENV['GRAFANA_OAUTH_CLIENT_ID'] = 'grafana-uid'
      ENV['KI_PLATTFORM_OAUTH_CLIENT_ID'] = 'ki-plattform-uid'
    end

    teardown do
      @original_env.each { |key, value| ENV[key] = value }
      Doorkeeper::Application.where(uid: UIDS).delete_all
    end

    test 'the applications that skipped the consent dialog are marked trusted, no other' do
      UIDS.each { |uid| Doorkeeper::Application.create!(name: uid, uid:, redirect_uri: 'https://example.org/callback') }

      Dir.mktmpdir do |project_configurations|
        File.write(File.join(project_configurations, 'oauth_trusted_client_ids.yml'), "- listed-uid\n")
        FileUtils.mkdir(File.join(project_configurations, Rails.env))
        File.write(File.join(project_configurations, Rails.env, 'oauth_trusted_client_ids.yml'), "- environment-listed-uid\n")

        DataCycleCore.stub(:configuration_paths, [Pathname(project_configurations)]) { MarkTrustedOauthApplications.new.up }
      end

      assert_equal ['environment-listed-uid', 'grafana-uid', 'ki-plattform-uid', 'listed-uid'], Doorkeeper::Application.where(uid: UIDS, trusted: true).order(:uid).pluck(:uid)
    end
  end
end
