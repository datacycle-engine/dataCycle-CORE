# frozen_string_literal: true

module DataCycleCore
  module Mcp
    module Tools
      # Discovery for create_content/update_content: the writable attribute names of a template, or
      # with an id of that content.
      # A tool of its own rather than an extension of get_schema, because the two lists serve
      # different namespaces -- get_schema/list_attributes describe the READING v4 API (api_name),
      # while this is about the internal property names writing goes through (see
      # Mcp::WritableAttributes).
      class ListWritableAttributes < Base
        self.tool_name = 'list_writable_attributes'
        input_schema do |locale|
          {
            type: 'object',
            properties: {
              template_name: { type: 'string', description: DataCycleCore::Mcp::TemplateLookup.argument_description(locale:) },
              id: { type: 'string', format: 'uuid', description: argument_description('id', locale:) }
            }
          }
        end

        # Returns the attributes the calling user may write, together with API name, type, unit and
        # concept scheme: with an id those of that content, which update_content slices against and
        # which can be far fewer than the template's on an imported content; else those of a new
        # content of the template, which create_content slices against.
        # locale: the labels in the mount's language, like every other description of this server.
        def call(arguments:, context:)
          content = if arguments[:id].present?
                      DataCycleCore::Mcp::ContentWriter.for(arguments:, context:).updatable_content!(arguments[:id])
                    else
                      DataCycleCore::Mcp::TemplateLookup.template_thing!(arguments[:template_name])
                    end

          {
            id: arguments[:id].presence,
            template_name: content.template_name,
            creatable: content.creatable?(nil),
            attributes: DataCycleCore::Mcp::WritableAttributes.new(content, user: context[:current_user], locale: context[:locale] || I18n.default_locale).to_a
          }.compact
        end
      end
    end
  end
end
