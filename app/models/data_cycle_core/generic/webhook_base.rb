# frozen_string_literal: true

module DataCycleCore
  module Generic
    class WebhookBase
      attr_reader :external_source, :target_type, :external_key, :access_token, :errors

      # Every api_strategy a system pushes contents through builds on this class and imports past
      # ExternalSystem#import_step, so a deactivated system is refused here (#52097).
      def initialize(external_source, _type, external_key, access_token)
        external_source&.ensure_activated!(:import)
        @external_source = external_source
        @external_key = external_key
        @access_token = access_token
        @errors = []
        @warnings = []
      end
    end
  end
end
