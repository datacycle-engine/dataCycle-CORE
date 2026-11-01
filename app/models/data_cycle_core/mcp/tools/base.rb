# frozen_string_literal: true

module DataCycleCore
  module Mcp
    module Tools
      # Domain base class for MCP tools. Deliberately simpler than MCP::Tool (SDK): an instance
      # method #call(arguments:, context:) rather than a class method -- Tools::Publication,
      # extended below, adapts it to the SDK interface.
      class Base
        extend DataCycleCore::Mcp::Tools::Publication
        extend DataCycleCore::Mcp::BadRequest

        class << self
          attr_accessor :tool_name
          attr_writer :description_key

          # Key of the tool description in config/locales/{de,en}.mcp.yml. Default: the tool_name.
          #
          # On every tool the two used to be the same string, declared by hand twice. That is not a
          # no-op in exactly one case: when a tool is renamed. The tool_name changes, the forgotten
          # description_key keeps pointing at the old locale entry -- and the tool silently carries
          # its predecessor's description instead of reporting a missing one.
          #
          # It stays settable for the case where several tools share one description.
          def description_key
            @description_key || tool_name
          end

          # Declares the input_schema lazily: the block runs at the first actual access (e.g.
          # to_mcp_tool), not at class load -- some schemas call openapi_property, which builds the
          # OpenAPI document through a DB query. Evaluated eagerly in the class body, that would
          # couple Zeitwerk's eager_load (and every autoload) to a live, migrated database (see the
          # ticket about app:zeitwerk:check without a DB in CI).
          #
          # The cache is PER LOCALE, and the block receives it as an argument: the argument
          # descriptions are localized just like the tool description. A single cache
          # (@input_schema ||=) froze the language to that of the first access in the process -- an
          # English client got English tool descriptions but German argument descriptions, and which
          # language a process served depended on which request hit it first.
          def input_schema(locale: I18n.default_locale, &block)
            if block
              @input_schema_block = block
            else
              input_schemas[locale] ||= reject_unknown_arguments(@input_schema_block.call(locale))
            end
          end

          # @return [Hash{Symbol => Hash}] the built schemas per locale.
          def input_schemas
            @input_schemas ||= {}
          end

          # Sets additionalProperties: false on the ROOT of every tool schema -- the mcp gem
          # validates with json_schemer against JSON Schema 2020-12, so the keyword takes effect.
          #
          # Without that boundary a mistyped or hallucinated parameter name is a no-op rather than an
          # error: "template_name" instead of "template_names" filters nothing and search_contents
          # answers with the endpoint's total -- read as an answer, a massively inflated number, with
          # applied_filters the only (easily missed) hint at it. With an LLM client the typo is the
          # likelier case, not the exception.
          #
          # Centrally here and not per tool, so a newly added tool cannot get through without the
          # boundary either (the same argument as for the query log in Publication#to_mcp_tool). Nested
          # objects stay the business of the respective schema: for some of them (search_contents'
          # schedule, the free-form data hash of the write tools) an open shape is intended.
          def reject_unknown_arguments(schema)
            return schema unless schema[:type] == 'object'
            return schema if schema.key?(:additionalProperties)

            schema.merge(additionalProperties: false)
          end

          # Rejects every value that is not a UUID where the schema declares format: 'uuid'. The mcp
          # gem validates the arguments with format: false (MCP::Tool::Schema#schemer), so the
          # declaration alone rejects nothing, and a pattern beside it would go to the model with
          # every request, once per id parameter. A concept NAME instead of the id ("wandern") is the
          # likeliest LLM mistake there; unchecked it ran into Mcp::FilterDescription's ::uuid[] cast
          # and came back as a PG::InvalidTextRepresentation.
          #
          # Recursive over the schema, because the element shape sits at different depths: two items
          # levels below classification_alias_id_groups, an array of arrays.
          def reject_non_uuids!(arguments)
            path, value = non_uuids(input_schema, arguments).first
            return if path.nil?

            bad_request!(path, DataCycleCore::Mcp::Translations.t('errors.not_a_uuid', value: value.truncate(60)))
          end

          # Localized tool description from config/locales/{de,en}.mcp.yml
          # (mcp.tools.<description_key>.description).
          def description(locale: I18n.default_locale)
            DataCycleCore::Mcp::Translations.t("tools.#{description_key}.description", locale:)
          end

          # Localized description of a tool argument from config/locales/{de,en}.mcp.yml
          # (mcp.tools.<description_key>.arguments.<path>). For nested objects path is dotted, e.g.
          # "attribute_condition.in".
          #
          # Separate from the tool description but in the same namespace: the argument texts used to
          # sit as German literals in the Ruby code and were thereby the only client-visible texts of
          # the server that could not be translated.
          def argument_description(path, locale:, **interpolations)
            DataCycleCore::Mcp::Translations.t("tools.#{description_key}.arguments.#{path}", locale:, **interpolations)
          end

          # Returns an input_schema property derived from the same OpenAPI document that
          # GET /api/config/openapi serves (DataCycleCore::Mcp::Document), instead of duplicating it
          # by hand. It raises on purpose when operation_id/param_name do not (any longer) exist --
          # silent drift between the tool schema and the OpenAPI documentation is worse than a
          # boot-time error.
          # @param locale [Symbol] language of the OpenAPI document -- without it the description
          # always came in I18n.default_locale, even for a client that asked for 'en'.
          # @param extra [String, nil] tool-specific hint appended to the OpenAPI description
          # (e.g. a precondition the generic OpenAPI text doesn't know about) -- localized through
          # #argument_description, not as a literal.
          def openapi_property(operation_id, param_name, locale: I18n.default_locale, extra: nil)
            schema = openapi_document(locale).path_parameter_schema(operation_id, param_name)
            # Name both causes: nil means "operation unknown OR parameter unknown", and a message
            # naming only the second sends the search in the wrong direction in the first case.
            raise "OpenAPI operation '#{operation_id}' is unknown or has no path parameter '#{param_name}' (tool: #{tool_name})" if schema.nil?

            # Deep, not shallow: #reject_non_uuids! matches node[:format], so a string-keyed
            # 'items' => { 'format' => 'uuid' } -- selectThings' uuid[] list, the first array
            # parameter read from OpenAPI -- would pass it by and ship unchecked UUIDs.
            property = schema.deep_symbolize_keys
            property[:description] = [property[:description], extra].compact.join(' ') if extra
            property
          end

          # The limit parameter's default as declared in the input_schema (JSON Schema `default`).
          #
          # That puts the value in exactly one place -- the place the client reads it from -- rather
          # than additionally as a literal in #call and a third time as prose ("default 20") in the
          # description.
          #
          # Language-independent although input_schema is not: what is localized are the
          # descriptions, not the default -- so the default language's schema suffices here.
          def default_limit
            input_schema.dig(:properties, :limit, :default)
          end

          # One OpenAPI document per language for ALL tools, rather than one per openapi_property
          # call: every instantiation builds the complete document (DocumentBuilder), and several
          # tools call openapi_property. The cache deliberately hangs off Base and
          # not off the respective subclass, or there would be one per tool. Lifetime as for the
          # schema cache above: one process, no invalidation -- a template change takes effect only
          # after a restart, exactly as before this change.
          def openapi_document(locale)
            Base.openapi_documents[locale] ||= DataCycleCore::Mcp::Document.new(locale:)
          end

          # @return [Hash{Symbol => DataCycleCore::Mcp::Document}] one document per locale, process-wide.
          def openapi_documents
            @openapi_documents ||= {}
          end

          private

          # [[path, value], ...] for every string below value whose schema node declares format: 'uuid'.
          def non_uuids(schema, value, path = nil)
            if schema[:format] == 'uuid'
              value.is_a?(String) && !value.uuid? ? [[path, value]] : []
            elsif value.is_a?(Array)
              value.each_with_index.flat_map { |item, index| non_uuids(schema[:items].to_h, item, "#{path}[#{index}]") }
            elsif value.is_a?(Hash)
              schema[:properties].to_h.flat_map { |name, property| value.key?(name) ? non_uuids(property, value[name], [path, name].compact.join('.')) : [] }
            else
              []
            end
          end
        end

        # Abstract: subclasses return the tool's result as a Hash/Array/String.
        def call(arguments:, context:)
          raise NotImplementedError, "#{self.class} must implement #call"
        end

        # Notices about THIS call, collected during #call and shipped in the envelope's `warnings`
        # (Tools::Publication) rather than inside the payload -- a client should see "the number you
        # are about to read rests on a filter that did not take effect" without first knowing which
        # nested key to look under.
        #
        # A collector rather than a return value, because the signal arises inside a collaborator
        # (Mcp::ConceptResolver, Mcp::FilterDescription) and would otherwise have to be threaded
        # back out through every return between there and here.
        def warnings
          @warnings ||= []
        end

        # When the oldest Mcp::Measurement behind THIS call's numbers was measured, shipped in the
        # envelope's `measured_at` (Tools::Publication): a cached count can be up to
        # Mcp::Measurement::STALE_TTL old, and a client can only qualify a number whose age it sees
        # (see Mcp::ConceptSchemeMetrics). nil for a tool reporting no cached numbers --
        # search_contents reads the cached template names, but counts live.
        attr_reader :measured_at

        private

        # Runs the block and keeps when the oldest measurement it read was measured as #measured_at.
        def report_measured_at(&)
          result, @measured_at = DataCycleCore::Mcp::Measurement.oldest_measured_at(&)
          result
        end

        # Not #warn: Kernel#warn already means "write to stderr" on every object, and a second
        # meaning on that name is what the same-name-same-meaning rule exists to prevent.
        def add_warning(*messages)
          warnings.concat(messages.flatten.compact_blank)
        end

        # The limit argument, otherwise the default declared in the schema (see .default_limit).
        #
        # It raises rather than falling to 0 when the tool declares no default at all: nil.to_i would
        # be a limit of 0, i.e. an empty hit list inside a successful response -- read as a result,
        # indistinguishable from "nothing found".
        def limit_from(arguments)
          limit = arguments[:limit].presence || self.class.default_limit
          raise "#{self.class} declares no 'default' for its limit property" if limit.nil?

          limit.to_i
        end

        # Template names in the mount's result space (endpoint or instance-wide) -- so that
        # attribute discovery (list_attributes) and the attribute details in search_contents'
        # applied_filters see the same section (as Mcp::EndpointFacets does for the facets). Read off
        # the cached template counts, which search_contents would otherwise repeat as a DISTINCT over
        # the result space with every call, sorted or not.
        def scope_template_names(context)
          DataCycleCore::Mcp::TemplateCounts.call(context[:base_query]).pluck(:template_name)
        end

        # The same names as they are now, for a check that must not reject a template the cached ones
        # do not know yet (Mcp::SortScope#sortable_attribute).
        def live_scope_template_names(context)
          context[:base_query].query.reorder(nil).reselect(:template_name).distinct.pluck(:template_name)
        end

        # Scheme representation for list_facets/facet_values: identity, measured metrics
        # (Mcp::ConceptSchemeMetrics) and the description the instance maintains for the tree, if any.
        #
        # Without a description a client sees only the tree name and has to guess the dimension from
        # it. The guess is not recognisably wrong: the client filters on a plausible tree, gets a
        # plausible number and reports it without reservation -- so where the session's language has
        # no description, the default locale's stands in.
        #
        # description is absent (rather than empty) when the tree has none -- which keeps
        # "not described" distinguishable from "described as empty". The metrics sit beside it and not
        # inside the text, because a description cannot state its own age (see
        # Mcp::ConceptSchemeMetrics).
        def describe_scheme(scheme, metrics:)
          {
            id: scheme.id,
            name: scheme.name,
            **metrics.for(scheme.id),
            description: DataCycleCore::Utility::Sanitize::String.plain_text(scheme.description.presence || scheme.description(locale: I18n.default_locale))
          }.compact
        end

        # Normalises an ApiRenderer's response to a hash and thins it to a point ceiling -- see
        # Mcp::SeriesPayload for both. One place for timeseries and elevation_profile, which take
        # the same route.
        def rendered_hash(result)
          payload = DataCycleCore::Mcp::SeriesPayload.new(result)

          add_warning(payload.warning)

          payload.to_h
        end
      end
    end
  end
end
