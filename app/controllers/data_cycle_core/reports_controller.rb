# frozen_string_literal: true

module DataCycleCore
  class ReportsController < ApplicationController
    authorize_resource class: false # from cancancan (authorize)

    def index
      @reports = DataCycleCore::Feature::ReportGenerator.global_reports
    end

    def download_report
      params = {}
      if permitted_params[:thing_id]
        thing = DataCycleCore::Thing.find(permitted_params[:thing_id])
        authorize! :download_content_report, thing
        params[:thing_id] = permitted_params[:thing_id]
      else
        authorize! :download_global_report, :report
      end
      params[:key] = permitted_params[:identifier]
      params.merge!(report_options)

      report_class, report_params = DataCycleCore::Feature::ReportGenerator.by_identifier(permitted_params[:identifier], thing)
      raise ActiveRecord::RecordNotFound if report_class.nil?
      raise DataCycleCore::Error::Download::InvalidSerializationFormatError, "invalid serialization format: #{permitted_params[:type]}" unless DataCycleCore::Feature::ReportGenerator.downloadable_as?(permitted_params[:identifier], permitted_params[:type], thing)

      params.reverse_merge!(report_params.symbolize_keys) if report_params.present?

      begin
        data, options = report_class.constantize.new(params:, locale: helpers.active_ui_locale, current_user:)
          .send(:"to_#{permitted_params[:type]}")
        send_data data, options
      rescue StandardError => e
        raise DataCycleCore::Error::Report::ProcessingError, e
      end
    end

    private

    def permitted_params
      @permitted_params ||= params.permit(*permitted_parameter_keys).compact_blank
    end

    def permitted_parameter_keys
      [:type, :identifier, :thing_id, { additional_params: {} }]
    end

    # What a request adds to the report's params, e.g. by_month and by_year for downloads_popular.
    # Never the content a report runs on: only the thing_id authorized above may set that.
    def report_options
      permitted_params[:additional_params].to_h.symbolize_keys.except(:thing_id)
    end
  end
end
