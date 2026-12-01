# frozen_string_literal: true

module DataCycleCore
  module Mcp
    module Tools
      # What a tool publishes to a client, and how a domain tool becomes one: its annotations, the
      # response envelope every tool shares, and the MCP::Tool that Servers::Base hands to
      # MCP::Server.
      #
      # Extended into Tools::Base rather than living there, which keeps that class what its own
      # comment calls it -- the DOMAIN base class, an instance #call(arguments:, context:) plus the
      # helpers a tool body needs. Everything here is the adapter to the SDK, and the two together
      # had grown past 300 lines.
      module Publication
        # Behavioural hints a client may act on WITHOUT calling the tool (offer it unasked, retry a
        # failed call, warn before a write). The default is the read case; create_content and
        # update_content override it.
        #
        # Declared rather than left to the gem, whose defaults are the spec's worst case
        # (destructive, non-idempotent, open world) -- undeclared, every read tool here would
        # announce itself as writing. open_world_hint: false throughout: both mounts read this
        # instance's own database and reach no service outside it.
        DEFAULT_ANNOTATIONS = { read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false }.freeze

        # The response envelope every tool shares: `ok` beside the tool's own payload under `data`.
        # Before it, a tool's result WAS the response, so a client had to learn 25 top-level shapes
        # and could not tell a status key from a payload key -- get_schema answers with `error` and
        # list_facets with `schemes`, at the same level and indistinguishable to a reader.
        #
        # data is deliberately unconstrained: the payloads genuinely differ, and once
        # validate_tool_call_results is switched on (off in the gem by default) a narrower type
        # would turn a renderer that returns an array into a failed call rather than a wrong schema.
        #
        # measured_at is when the counts in data were measured, for a tool reporting cached ones
        # (Tools::Base#measured_at), and absent otherwise.
        #
        # warnings is absent rather than empty when a call has none: a key that is [] on almost
        # every response trains a client to skip it, and the one call that does warn then reads like
        # all the others.
        #
        # No error case here -- the gem skips validation for isError responses
        # (Server#validate_tool_call_result!), and errors travel as {ok: false, errors: [...]},
        # which keeps the {source:, title:, detail:} shape Mcp::ErrorMapper shares with the REST API.
        OUTPUT_SCHEMA = {
          type: 'object',
          properties: {
            ok: { type: 'boolean' },
            data: { description: "the tool's payload" },
            measured_at: { type: 'string', format: 'date-time', description: 'when the counts in data were measured' },
            warnings: { type: 'array', items: { type: 'string' } }
          },
          required: ['ok', 'data']
        }.freeze

        # The most a successful response may carry, measured as its compact JSON text (Open WebUI
        # hands its model the structured content pretty-printed, a list up to 40% longer). A tool result
        # stays in the context for every later step of the chat, and a model reads coordinates at
        # about one token per character, so one oversized result fails every step after it,
        # whichever tool produced it. Twice the largest regular answer measured: a get_content of
        # 50 kB, a tour with 42 kB of directions.
        MAX_RESPONSE_BYTES = 100_000

        # Declared per tool as `self.annotations = {...}`; see #annotations for the merge.
        attr_writer :annotations

        # DEFAULT_ANNOTATIONS merged with a subclass's override, so a writing tool declares only what
        # differs from the read case.
        def annotations
          DEFAULT_ANNOTATIONS.merge(@annotations.to_h)
        end

        # Answers a response above MAX_RESPONSE_BYTES with an error that tells the model to narrow the
        # call -- a truncated JSON text would not parse, and a dropped part would read as complete.
        # A tool whose call has nothing to narrow, get_content with its single id, names its own way
        # out under mcp.tools.<description_key>.response_too_large.
        #
        # @param text [String] the response's JSON text
        # @param locale [Symbol] the mount's language, for the message
        # @raise [DataCycleCore::Error::Api::BadRequestError]
        def reject_oversized!(text, locale:)
          return if text.bytesize <= MAX_RESPONSE_BYTES

          advice = DataCycleCore::Mcp::Translations.t("tools.#{description_key}.response_too_large", default: :'mcp.errors.response_too_large_advice', locale:)
          bad_request!(nil, DataCycleCore::Mcp::Translations.t('errors.response_too_large', size: text.bytesize.fdiv(1000).ceil, limit: MAX_RESPONSE_BYTES / 1000, advice:, locale:), 'response_too_large')
        end

        # Builds an MCP::Tool subclass that MCP::Server.new(tools: [...]) can consume directly.
        # description: the already resolved (localized, interpolated) description.
        #
        # The query log runs along here TOO (Mcp::QueryLog): this block is the only place every
        # tool call of both mounts passes through -- in the tools themselves the same thing would
        # have to be repeated per tool and a new tool would silently arrive unlogged.
        def to_mcp_tool(description:, locale: I18n.default_locale)
          domain_tool_class = self

          MCP::Tool.define(
            name: tool_name,
            description:,
            input_schema: input_schema(locale:),
            output_schema: OUTPUT_SCHEMA,
            annotations:
          ) do |server_context:, **arguments|
            # The call runs in the mount's language. The API controllers do NOT set I18n.locale
            # (see Mcp::ContentWriter#with_write_locale), so it stayed the instance's default
            # language -- and everything that draws its language from the environment therefore
            # answered in German while the tool and argument descriptions of the same server were
            # already English: the names of the concepts and the descriptions of the trees (Concept
            # and ConceptScheme translate them through mobility via I18n.locale) and the name search
            # in Mcp::ConceptResolver (name_i18n ->> locale).
            #
            # Here and not per tool, for the same reason as the query log below: this is the
            # only place every tool call of both mounts passes through -- repeated per tool, a
            # newly added one would silently come back out in the default language again.
            # with_indifferent_access, because the arguments arrive symbolized ONLY at the top
            # level: the mcp gem splats them as keywords (**arguments), but nested objects stay the
            # string-keyed hashes from the JSON. Measured with near: {"lat" => 47.1}:
            # arguments.keys == [:near], arguments[:near].keys == ["lat", "lon", "radius_km"],
            # arguments[:near][:lat] == nil.
            #
            # That is the most dangerous kind of error in this layer, because it does NOT raise: a
            # dig with a symbol returns nil, the filter or the sort comes out ineffective, and
            # applied_filters still reports it as applied. Measured with
            # sort: {attribute: "distance"} + near -- geo_value produced [nil, nil],
            # Filter::Sortable::Proximity#sort_proximity_geographic discards invalid coordinates
            # silently (`return self unless valid_geographic_coordinates?`), and the client got an
            # unsorted list presenting itself as a distance ranking.
            #
            # Two places had already guarded this individually (Mcp::AttributeFilter
            # #build_filters, Mcp::FilterSteps#near_step), a third had not -- hence here, at the one
            # place every tool call of both mounts passes through. The local normalisations stay:
            # they keep their classes sound for direct calls too.
            arguments = arguments.with_indifferent_access

            tool = domain_tool_class.new
            result = I18n.with_locale(locale) do
              domain_tool_class.reject_non_uuids!(arguments)
              tool.call(arguments:, context: server_context)
            end

            envelope = { ok: true, data: result, measured_at: tool.measured_at&.iso8601, warnings: tool.warnings.presence }.compact.as_json
            text = JSON.generate(envelope)
            domain_tool_class.reject_oversized!(text, locale:)

            DataCycleCore::Mcp::QueryLog.record(context: server_context, tool: domain_tool_class, arguments:, result:)

            # Both halves carry the SAME envelope: the text block is what a client without
            # structuredContent support reads, and the two used to diverge -- a String result went
            # out as bare text with no structured content beside it at all.
            #
            # as_json above turns them into the same values: the gem sends the structured content
            # through to_json, which writes a time in ISO 8601, where JSON.generate would write it
            # through to_s. Open WebUI appends the structured content as a second block unless the
            # text parses to it, and its model would read every search_contents item twice.
            MCP::Tool::Response.new(
              [{ type: 'text', text: }],
              structured_content: envelope
            )
          rescue StandardError => e
            # rescued, an error reaches AppSignal only when reported, as a database outage has to
            Rails.error.report(e, handled: true) if DataCycleCore::Error.database_unavailable?(e)

            # locale as for the result: an error message is the text a client shows the user, and
            # it was the only client-visible text of this server hard-wired to English -- on a
            # German mount too.
            error_payload = DataCycleCore::Mcp::ErrorMapper.call(e, locale:)

            DataCycleCore::Mcp::QueryLog.record(context: server_context, tool: domain_tool_class, arguments:, error: e)

            envelope = { ok: false, **error_payload }.as_json

            MCP::Tool::Response.new(
              [{ type: 'text', text: JSON.generate(envelope) }],
              error: true,
              structured_content: envelope
            )
          end
        end
      end
    end
  end
end
