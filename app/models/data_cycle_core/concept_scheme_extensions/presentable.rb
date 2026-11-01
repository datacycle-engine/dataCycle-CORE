# frozen_string_literal: true

module DataCycleCore
  module ConceptSchemeExtensions
    # The scheme's translated description, for the classification admin, the API and MCP.
    # DataCycleCore::ConceptScheme::History answers it as well, because the API serves deleted schemes.
    module Presentable
      extend ActiveSupport::Concern

      included do
        extend ::Mobility

        translates :description, column_suffix: '_i18n', backend: :jsonb
      end

      # @return [Array<Symbol>] the locales the description is maintained in
      def translated_locales
        description_i18n.compact_blank.keys.map(&:to_sym)
      end
    end
  end
end
