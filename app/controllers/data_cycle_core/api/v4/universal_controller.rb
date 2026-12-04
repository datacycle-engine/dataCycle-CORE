# frozen_string_literal: true

module DataCycleCore
  module Api
    module V4
      class UniversalController < ::DataCycleCore::Api::V4::ApiBaseController
        before_action :prepare_url_parameters

        def permitted_params
          @permitted_params ||= params.permit(*permitted_parameter_keys)
        end

        def show
          if permitted_params[:id].blank?
            render json: { error: 'No id given!' }, layout: false, status: :bad_request
          elsif DataCycleCore::Thing.find_by(id: permitted_params[:id]).present?
            redirect_to api_v4_thing_path(id: permitted_params[:id], params: redirect_params)
          elsif DataCycleCore::ConceptScheme.find_by(id: permitted_params[:id]).present?
            redirect_to api_v4_concept_scheme_path(id: permitted_params[:id], params: redirect_params)
          elsif (concept = DataCycleCore::Concept.find_by(id: permitted_params[:id])).present?
            redirect_to classifications_api_v4_concept_scheme_path(id: concept.concept_scheme_id, classification_id: permitted_params[:id], params: redirect_params)
          elsif (@content = DataCycleCore::Schedule.find_by(id: permitted_params[:id])).present?
            render template: 'data_cycle_core/api/v4/schedules/show', locals: { id: permitted_params[:id] }, layout: false
          elsif (id = DataCycleCore::Thing.find_by('id::VARCHAR ILIKE ?', "#{permitted_params[:id][0..-14]}%")&.id).present? # for generated uuids in e.g. DZT exported Things
            redirect_to api_v4_thing_path(id:, params: redirect_params)
          else
            render json: { error: "Could not find any item with id=#{permitted_params[:id]}" }, layout: false, status: :bad_request
          end
        end

        private

        def permitted_parameter_keys
          super + [:id, :language]
        end

        def redirect_params
          without_path_prefix(permitted_params.except(:id))
        end
      end
    end
  end
end
