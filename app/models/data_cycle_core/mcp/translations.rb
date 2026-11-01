# frozen_string_literal: true

module DataCycleCore
  module Mcp
    # The language-dependent texts MCP hands a client: the tool and resource texts under the "mcp."
    # namespace, and concept names.
    module Translations
      module_function

      # Translates key under the "mcp." namespace; options are passed through to I18n.t.
      def t(key, **)
        I18n.t("mcp.#{key}", **)
      end

      # A concept's name in the session language, else its internal name: an imported concept can
      # lack a name in that language, and resolve_concepts finds it by its internal name all the same
      # -- the client then got a populated concept as name: null.
      def concept_name(concept)
        concept.name.presence || concept.internal_name
      end
    end
  end
end
