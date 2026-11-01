# frozen_string_literal: true

module DataCycleCore
  module Mcp
    module Tools
      # Returns a download URL rather than the file itself: the REST downloads are synchronous
      # ActionController::Live streaming (Content-Disposition: attachment), not JSON -- an MCP tool
      # cannot reproduce a live response stream in-process.
      class Download < Base
        include DataCycleCore::Mcp::BadRequest

        self.tool_name = 'download'
        input_schema do |locale|
          {
            type: 'object',
            properties: {
              id: openapi_property('downloadThing', 'content_id', locale:, extra: argument_description('id', locale:)),
              # format: dynamic per instance and target
              # (Feature::Download.downloadable_formats), with no static enum derivable
              # from the OpenAPI documentation -- hence a free string.
              format: { type: 'string', description: argument_description('format', locale:) }
            },
            required: ['format']
          }
        end

        # Builds the signed download URL for a single content or for the whole endpoint.
        #
        # With a language, because the REST download scopes its query to the default locale without
        # one, while this mount queries every language: the URL of a content without a German
        # translation answered 404. A content goes in the session's language where it has one and in
        # its first otherwise, as Mcp::ContentPayload renders it.
        def call(arguments:, context:)
          stored_filter = context[:stored_filter]
          target = arguments[:id].present? ? context[:base_query].query.find(arguments[:id]) : stored_filter
          formats = DataCycleCore::Feature::Download.downloadable_formats(target, :content)

          bad_request!('format', format_error(arguments[:format], formats), 'invalid_format') if formats.exclude?(arguments[:format])

          path = if arguments[:id].present?
                   DataCycleCore::Engine.routes.url_helpers.api_v4_download_thing_path(id: stored_filter.id, content_id: arguments[:id], serializeFormat: arguments[:format], language: target.first_available_locale)
                 else
                   DataCycleCore::Engine.routes.url_helpers.api_v4_download_endpoint_path(id: stored_filter.id, serializeFormat: arguments[:format], language: endpoint_languages(stored_filter))
                 end

          {
            url: "#{context[:base_url]}#{path}",
            format: arguments[:format],
            # Localized like every other client-visible text: as a German literal this hint was the
            # only part of the response that did not follow the mount's language.
            note: DataCycleCore::Mcp::Translations.t('tools.download.note')
          }
        end

        private

        def format_error(format, formats)
          return DataCycleCore::Mcp::Translations.t('errors.download_not_allowed') if formats.empty?

          DataCycleCore::Mcp::Translations.t('errors.download_format_not_allowed', requested: format, enabled: formats.join(', '))
        end

        # The languages this mount queries, the session's first, since the REST download serializes
        # in the first one. The REST API does not know 'all' (Mcp::QUERY_LANGUAGE) and takes the list
        # of every locale instead.
        def endpoint_languages(stored_filter)
          languages = Array(stored_filter.language).map(&:to_s)
          languages = I18n.available_locales.map(&:to_s) if languages.include?('all')

          (([I18n.locale.to_s] + languages) & languages).join(',')
        end
      end
    end
  end
end
