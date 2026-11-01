# frozen_string_literal: true

module DataCycleCore
  module Oauth
    class ApplicationsController < Doorkeeper::ApplicationsController
      include DataCycleCore::ErrorHandler

      layout 'data_cycle_core/application'

      private

      def application_params
        super.merge(params.require(:doorkeeper_application).permit(:trusted))
      end
    end
  end
end
