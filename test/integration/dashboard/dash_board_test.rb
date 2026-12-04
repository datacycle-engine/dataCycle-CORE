# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Dashboard
    class DashBoardTest < ActionDispatch::IntegrationTest
      include Devise::Test::IntegrationHelpers
      include Engine.routes.url_helpers

      setup do
        @routes = Engine.routes
        @system_admin = DataCycleCore::User.find_or_create_by!(email: 'system-admin@datacycle.at') do |user|
          user.given_name = 'System'
          user.password = 'Zx91KQp420aBvT7Lm'
          user.confirmed_at = 1.day.ago
          user.providers = { 'pixelpoint_aad_v2' => 'test-system-admin' } # system_admin role requires an OAuth provider
          user.role = DataCycleCore::Role.find_by(name: 'system_admin')
        end
        # default sign-in: super_admin, who must NOT have access to the computed-attributes feature
        sign_in(User.find_by(email: 'admin@datacycle.at'))
      end

      test 'admin dashboard' do
        get admin_path

        assert_response :success
      end

      # deactivated systems are struck through in every section, not only among the importers (#52097)
      test 'admin dashboard marks a deactivated export module as deactivated' do
        DataCycleCore::ExternalSystem.create!(
          name: 'Deactivated Dashboard Export',
          deactivated: true,
          config: { 'export_config' => { 'endpoint' => 'DataCycleCore::Export::Generic::Endpoint' } }
        )

        get admin_path

        assert_response :success
        card = response.parsed_body.at_xpath("//h5[normalize-space(text())='Deactivated Dashboard Export']/ancestor::div[contains(concat(' ', normalize-space(@class), ' '), ' card ')][1]")

        assert(card, 'export module card not rendered')
        assert_includes(card['class'].split, 'deactivated')
      end

      test 'admin dashboard counts the modules of every section and collapses the foreign modules' do
        # the test data holds no export or service module
        DataCycleCore::ExternalSystem.create!(name: 'Dashboard Export Module', config: { 'export_config' => { 'endpoint' => 'DataCycleCore::Export::Generic::Endpoint' } })
        DataCycleCore::ExternalSystem.create!(name: 'Dashboard Service Module', credentials: { 'api_key' => 'dashboard' })
        DataCycleCore::ExternalSystem.create!(name: 'Dashboard Foreign Module')
        grouped = DataCycleCore::ExternalSystem.grouped_by_type

        get admin_path

        assert_response :success
        grouped.each do |type, modules|
          assert_select 'h4', text: /#{type} modules\s+#{modules.size}\b/
        end
        assert_select 'details.collapsible-modules:not([open])' do
          assert_select 'summary h4 .module-count', text: grouped[:foreign].size.to_s
          assert_select '.card h5', text: 'Dashboard Foreign Module'
        end
      end

      test 'system_admin enqueues a job to update computed attributes (html fallback)' do
        sign_in(@system_admin)

        enqueued_args = nil
        DataCycleCore::RunTaskJob.stub(:perform_later, ->(*args) { enqueued_args = args }) do
          post admin_update_computed_attributes_path, params: { templates_or_collection_id: 'Image', webhooks: 'false', computed_name: ['slug'] }
        end

        assert_redirected_to admin_path
        assert_equal ['dc:update_data:computed_attributes', ['Image', false, 'slug']], enqueued_args
      end

      test 'system_admin enqueues a job and refreshes the dashboard via turbo_stream without reloading' do
        sign_in(@system_admin)

        enqueued_args = nil
        DataCycleCore::RunTaskJob.stub(:perform_later, ->(*args) { enqueued_args = args }) do
          post admin_update_computed_attributes_path,
               params: { templates_or_collection_id: 'Image', webhooks: 'false', computed_name: ['slug'] },
               headers: { 'Accept' => 'text/vnd.turbo-stream.html' }
        end

        assert_response :success
        assert_equal 'text/vnd.turbo-stream.html', response.media_type
        assert_equal ['dc:update_data:computed_attributes', ['Image', false, 'slug']], enqueued_args
        # streams the flash and refreshes the job queue in place instead of redirecting
        assert_includes response.body, 'target="flash-messages"'
        assert_includes response.body, 'target="jobs_queue_title"'
        assert_includes response.body, 'target="jobs_queue_body"'
      end

      test 'system_admin does not enqueue a job when no computed attribute is selected' do
        sign_in(@system_admin)

        enqueued = false
        DataCycleCore::RunTaskJob.stub(:perform_later, ->(*_args) { enqueued = true }) do
          post admin_update_computed_attributes_path, params: { templates_or_collection_id: 'Image', computed_name: [''] }
        end

        assert_not enqueued
      end

      test 'system_admin gets a turbo_stream error flash when input is missing' do
        sign_in(@system_admin)

        enqueued = false
        DataCycleCore::RunTaskJob.stub(:perform_later, ->(*_args) { enqueued = true }) do
          post admin_update_computed_attributes_path,
               params: { templates_or_collection_id: 'Image', computed_name: [''] },
               headers: { 'Accept' => 'text/vnd.turbo-stream.html' }
        end

        assert_not enqueued
        assert_response :success
        assert_equal 'text/vnd.turbo-stream.html', response.media_type
        assert_includes response.body, 'target="flash-messages"'
      end

      test 'system_admin lazily renders the computed attributes form turbo-frame' do
        sign_in(@system_admin)

        get admin_computed_attributes_form_path

        assert_response :success
        assert_includes response.body, 'turbo-frame'
        assert_includes response.body, 'admin_dashboard_computed_attributes_form'
        assert_includes response.body, 'update-computed-attributes-form'
      end

      test 'super_admin cannot access the computed attributes feature' do
        get admin_computed_attributes_form_path

        assert_response :redirect

        enqueued = false
        DataCycleCore::RunTaskJob.stub(:perform_later, ->(*_args) { enqueued = true }) do
          post admin_update_computed_attributes_path, params: { templates_or_collection_id: 'Image', computed_name: ['slug'] }
        end

        assert_not enqueued
      end

      test 'system_admin sees the live logs' do
        sign_in(@system_admin)

        get admin_path

        assert_response :success
        assert_select '#admin-dashboard-live-log-content'
      end

      test 'super_admin does not see the live logs, even with a Pixelpoint login' do
        sign_in(build_user_with_pixelpoint_login('super_admin'))

        get admin_path

        assert_response :success
        assert_select '#admin-dashboard-live-log-content', false
      end

      test 'pg_stats renders the database statistics' do
        get admin_pg_stats_path

        assert_response :success
      end

      # Enqueuing/destroying jobs fires after_enqueue/after_destroy_commit dashboard
      # broadcasts (Turbo::Throttler) that loop/raise inside the test harness; stub them out.
      def without_job_broadcasts(&)
        DataCycleCore::StatsJobQueue.stub(:broadcast_throttled_jobs_reload, nil) do
          DataCycleCore::StatsJobQueue.stub(:broadcast_jobs_reload, nil, &)
        end
      end

      # The import jobs run inline in the test adapter and their #perform requires keyword
      # args the controller doesn't pass; stub the job builder with a no-op double so only
      # the controller's enqueue branch is exercised.
      def fake_dashboard_job(duplicate: false)
        job = Object.new
        job.define_singleton_method(:queue_name) { 'importers' }
        job.define_singleton_method(:duplicate_queued_with_args?) { duplicate }
        # enqueue's return value is unused by the controller
        job.define_singleton_method(:enqueue) { nil }
        job
      end

      test 'download enqueues a download job and redirects' do
        external_source = DataCycleCore::ExternalSystem.first

        DataCycleCore::DownloadJob.stub(:new, fake_dashboard_job) do
          post admin_download_path(external_source.id), params: { mode: 'full' }
        end

        assert_response :redirect
      end

      test 'download reports a running job when one is already queued' do
        external_source = DataCycleCore::ExternalSystem.first

        DataCycleCore::DownloadJob.stub(:new, fake_dashboard_job(duplicate: true)) do
          post admin_download_path(external_source.id), params: { mode: 'full' }
        end

        assert_response :redirect
      end

      test 'import enqueues an import-only job and refreshes via turbo_stream' do
        external_source = DataCycleCore::ExternalSystem.first

        DataCycleCore::ImportOnlyJob.stub(:new, fake_dashboard_job) do
          post admin_import_path(external_source.id), params: { mode: 'incremental' }, headers: { 'Accept' => 'text/vnd.turbo-stream.html' }
        end

        assert_response :success
        assert_equal 'text/vnd.turbo-stream.html', response.media_type
        assert_includes response.body, 'target="jobs_queue_title"'
      end

      test 'download_import enqueues a combined job and redirects' do
        external_source = DataCycleCore::ExternalSystem.first

        DataCycleCore::ImportJob.stub(:new, fake_dashboard_job) do
          post admin_download_import_path(external_source.id), params: { mode: 'full' }
        end

        assert_response :redirect
      end

      test 'delete_queue destroys a queued job' do
        active_job = DataCycleCore::RebuildClassificationMappingsJob.new
        job = SolidQueue::Job.create!(
          queue_name: 'default',
          class_name: active_job.class.name,
          arguments: active_job.serialize,
          concurrency_key: active_job.concurrency_key
        )

        without_job_broadcasts do
          delete admin_delete_queue_path(job.id)
        end

        assert_response :redirect
        assert_not SolidQueue::Job.exists?(job.id)
      end

      test 'rebuild_classification_mappings queues a job and redirects (html)' do
        DataCycleCore::RebuildClassificationMappingsJob.stub(:perform_later, nil) do
          post admin_rebuild_classification_mappings_path
        end

        assert_redirected_to admin_path
      end

      test 'rebuild_classification_mappings queues a job and refreshes via turbo_stream' do
        DataCycleCore::RebuildClassificationMappingsJob.stub(:perform_later, nil) do
          post admin_rebuild_classification_mappings_path, headers: { 'Accept' => 'text/vnd.turbo-stream.html' }
        end

        assert_response :success
        assert_equal 'text/vnd.turbo-stream.html', response.media_type
        assert_includes response.body, 'target="flash-messages"'
      end

      test 'import_module renders mongo statistics for an external source' do
        external_source = DataCycleCore::ExternalSystem.first

        get admin_import_module_path, params: { id: external_source.id }

        assert_response :success
      end

      # [#51777] The mode reaches the job as a plain request parameter, so the button is the only
      # thing that makes full_delta reachable from the dashboard at all.
      test 'import_module offers the full_delta mode in the download and import row' do
        external_source = DataCycleCore::ExternalSystem.first

        get admin_import_module_path, params: { id: external_source.id }

        assert_response :success
        assert_includes response.body, admin_download_import_path(id: external_source.id, mode: 'full_delta')
        assert_not_includes response.body, 'translation missing'
      end

      test 'activity_details returns json for each supported type' do
        ['summary', 'user_summary', 'details'].each do |type|
          get admin_activity_details_path(type)

          assert_response :success
          assert response.parsed_body.key?('data')
        end
      end

      test 'activity_details returns an error for an unknown type' do
        get admin_activity_details_path('bogus')

        assert_response :success
        assert response.parsed_body.key?('error')
      end
    end
  end
end
