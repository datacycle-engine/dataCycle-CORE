# frozen_string_literal: true

module DataCycleCore
  module Generic
    module Common
      # Cleanup limited to the contents an import generated itself, recognised by +external_key_prefix+.
      # Without that prefix Cleanup destroys every unlinked content of the template, so this step
      # refuses to run; a core that predates it fails the step contract on its name instead.
      module CleanupGenerated
        # :nodoc:
        def self.import_data(utility_object:, options:)
          raise ArgumentError, "#{name} needs import.external_key_prefix" if options.dig(:import, :external_key_prefix).blank?

          Cleanup.import_data(utility_object:, options:)
        end
      end
    end
  end
end
