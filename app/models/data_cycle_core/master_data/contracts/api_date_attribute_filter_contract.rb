# frozen_string_literal: true

module DataCycleCore
  module MasterData
    module Contracts
      # Validates one date attribute under filter[attribute] (dct:modified, eventSchedule, ...) - see
      # ApiService::FilterValidation#validate_api_wrapped_filters for where it replaces ApiFilterContract.
      class ApiDateAttributeFilterContract < BaseContract
        params(DATE_ATTRIBUTE_FILTER)
      end
    end
  end
end
