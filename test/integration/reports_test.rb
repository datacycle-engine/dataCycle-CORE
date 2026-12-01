# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ReportsTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    setup do
      sign_in(User.find_by(email: 'tester@datacycle.at'))
    end

    test 'download_report streams an enabled global report' do
      post download_reports_path, params: { identifier: 'downloads_popular', type: 'csv' }

      assert_response :success
      assert_equal 'text/csv', response.media_type
    end

    test 'download_report answers 404 for a report the instance does not enable' do
      post download_reports_path, params: { identifier: 'stored_searches_usage', type: 'csv' }

      assert_response :not_found
    end

    test 'download_report answers 404 for a report no configuration defines' do
      post download_reports_path, params: { identifier: 'user_info_activity', type: 'csv' }

      assert_response :not_found
    end

    # `s` would otherwise reach Object#to_s through the report's `to_<type>` dispatch.
    test 'download_report refuses a format the report does not offer, before building it' do
      DataCycleCore::Report::Downloads::Popular.stub(:new, ->(**) { flunk('report built for a refused format') }) do
        [{ type: 'pdf' }, { type: 's' }, {}].each do |type_param|
          post download_reports_path, params: { identifier: 'downloads_popular', **type_param }, headers: { referer: reports_path }

          assert_redirected_to reports_path
          assert_equal I18n.t('exceptions.data_cycle_core/error/download/invalid_serialization_format_error', locale: DataCycleCore.ui_locales.first), flash[:alert]
        end
      end
    end

    test 'download_report runs a content report on the authorized content, whatever additional_params name' do
      image = DataCycleCore::TestPreparations.create_content(template_name: 'Bild', data_hash: { name: 'Report target' })
      csv_report = Struct.new(:to_csv).new(['', { filename: 'report.csv', type: 'text/csv' }])
      report_params = nil
      build_report = lambda do |params:, **|
        report_params = params
        csv_report
      end

      DataCycleCore::Report::Downloads::Content.stub(:new, build_report) do
        post download_reports_path, params: { identifier: 'downloads_content', type: 'csv', thing_id: image.id, additional_params: { thing_id: SecureRandom.uuid, by_year: 2026 } }
      end

      assert_response :success
      assert_equal image.id, report_params[:thing_id]
      assert_equal '2026', report_params[:by_year]
    end
  end
end
