# frozen_string_literal: true

module DataCycleCore
  # Captures the <type>_failed_repeatedly.datacycle notifications that
  # ExternalSystem#check_for_repeated_failure emits, e.g.
  # capture_repeated_failures('download') { system.check_for_repeated_failure('download', nil, 'places') }.
  module RepeatedFailureHelper
    # @param type [String] 'import' or 'download'
    # @return [Array<Array>] every notification the block emitted, as raw subscriber args
    def capture_repeated_failures(type = 'import', &)
      events = []
      ActiveSupport::Notifications.subscribed(->(*args) { events << args }, "#{type}_failed_repeatedly.datacycle", &)
      events
    end
  end
end

ActiveSupport.on_load(:active_support_test_case) { include DataCycleCore::RepeatedFailureHelper }
