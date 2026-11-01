# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Mcp
    # Assertions that must hold for EVERY tool -- iterated over the registry rather than repeated per
    # tool, so a newly added tool cannot slip past them silently.
    class ToolContractTest < DataCycleCore::TestCases::ActiveSupportTestCase
      ALL_TOOLS = (
        DataCycleCore::Mcp::Servers::GlobalServer::TOOLS +
        DataCycleCore::Mcp::Servers::SingleEndpointServer::TOOLS +
        DataCycleCore::Mcp::Servers::Base::WRITE_TOOLS
      ).uniq.freeze

      # Every language this installation carries -- not hard-coded to [:de, :en]: an instance with a
      # third language should see its untranslated descriptions HERE and not first at the client.
      def locales = I18n.available_locales
      CONDITION_OPERATORS = [:in, :not_in].freeze

      # Without this boundary a mistyped parameter name is a no-op rather than an error:
      # "template_name" instead of "template_names" filters nothing, and search_contents answers with
      # the endpoint's total -- read as an answer, a massively inflated number.
      test 'every tool rejects unknown arguments' do
        offenders = ALL_TOOLS.reject { |tool| tool.input_schema[:additionalProperties] == false }

        assert_empty offenders.map(&:tool_name), 'input_schema root must set additionalProperties: false'
      end

      test 'every tool has a name and a resolvable description' do
        ALL_TOOLS.each do |tool|
          assert_predicate tool.tool_name, :present?
          locales.each do |locale|
            description = tool.description(locale:)

            assert_predicate description, :present?
            assert_not_includes description, 'translation missing', "#{tool.tool_name} (#{locale})"
          end
        end
      end

      # The attribute condition is the only place where a schema-conformant input could still filter
      # nothing ("in": {}) -- hence minProperties in addition to the server-side check in
      # Mcp::AttributeFilter#build_filters.
      test 'attribute conditions cannot be empty' do
        condition = DataCycleCore::Mcp::Tools::SearchContents.input_schema.dig(:properties, :attributes, :items)

        # slice rather than refute: refute(nil) would be green although the keyword is then not set
        # at all.
        assert_equal({ additionalProperties: false }, condition.slice(:additionalProperties))
        CONDITION_OPERATORS.each do |key|
          assert_equal({ minProperties: 1, additionalProperties: false }, condition.dig(:properties, key).slice(:minProperties, :additionalProperties), key)
        end
      end

      # A concept NAME instead of the UUID ("wandern" rather than the alias id) is the likeliest LLM
      # mistake at these parameters, and items: {type: 'string'} invites it. Without the declaration
      # nothing rejects it and it runs all the way into the query -- in Mcp::FilterDescription into
      # a ::uuid[] cast that aborts with a PG::InvalidTextRepresentation instead of saying what to
      # change.
      #
      # Over the registry and not per tool, so a newly added id parameter cannot slip past the
      # declaration (the same argument as for additionalProperties above). The pattern catches BOTH
      # spellings -- `ids` without a prefix as well as `content_ids` -- because the first cut
      # (/_ids\z/) let 9 of the 13 id parameters through unnoticed: the singular `id`/`*_id` ones and
      # a bare `ids`.
      ID_PARAMETER_NAME = /(\A|_)ids?\z|_id_groups\z/
      test 'every id parameter declares the uuid form' do
        offenders = ALL_TOOLS.flat_map do |tool|
          tool.input_schema[:properties].to_h.filter_map do |name, property|
            next unless name.to_s.match?(ID_PARAMETER_NAME)

            "#{tool.tool_name}.#{name}" unless value_schema(property)[:format] == 'uuid'
          end
        end

        assert_empty offenders, "id parameters must declare format: 'uuid' (Tools::Base.reject_non_uuids! enforces it); an id that is NOT a UUID belongs out of ID_PARAMETER_NAME with a reason"
      end

      # Checked against a throwaway tool rather than the real ones, because what has to be covered
      # here are the DEPTHS: nested objects and the array of arrays each occur only once in the real
      # set, and a lost recursion level would not be recognisable from outside as a missing check.
      test 'reject_non_uuids! checks format uuid at every depth and names the path' do
        uuid = SecureRandom.uuid
        tool = uuid_format_probe_tool

        assert_nothing_raised { tool.reject_non_uuids!({ id: uuid, ids: [uuid], id_groups: [[uuid]], nested: { id: uuid }, name: 'wandern' }.with_indifferent_access) }

        {
          'id' => { id: 'wandern' },
          'ids[1]' => { ids: [uuid, 'wandern'] },
          'id_groups[0][1]' => { id_groups: [[uuid, 'wandern']] },
          'nested.id' => { nested: { id: 'wandern' } }
        }.each do |path, arguments|
          error = assert_raises(DataCycleCore::Error::Api::BadRequestError) { tool.reject_non_uuids!(arguments.with_indifferent_access) }

          assert_equal path, error.data[:parameter_path]
        end
      end

      # String#uuid? anchors with \A/\z, so a UUID with a second line appended does not pass -- the
      # schema pattern this check replaces let it through, because json_schemer reads ^/$ as line
      # anchors.
      test 'reject_non_uuids! accepts exactly the canonical uuid form' do
        uuid = SecureRandom.uuid
        tool = uuid_format_probe_tool

        [uuid, uuid.upcase].each do |value|
          assert_nothing_raised { tool.reject_non_uuids!({ id: value }.with_indifferent_access) }
        end

        ['wandern', '', uuid.delete('-'), "#{uuid} ", "x#{uuid}", "wandern\n#{uuid}", "#{uuid}\nwandern"].each do |value|
          assert_raises(DataCycleCore::Error::Api::BadRequestError, value.inspect) { tool.reject_non_uuids!({ id: value }.with_indifferent_access) }
        end
      end

      # Tool descriptions go to every installation. A measurement from ONE instance set in concrete
      # there is therefore wrong for every other and goes stale here with the next import -- the
      # tools supply the numbers at runtime (count, largest_single_variant_count, coverage, explain).
      test 'tool descriptions carry no measured instance counts' do
        offenders = []

        locales.each do |locale|
          I18n.t('mcp.tools', locale:).each do |key, value|
            next if value[:description].blank?

            offenders << "#{locale}.#{key}" if value[:description].match?(/(gemessen|measured)[^.]*\d{2,}/i)
          end
        end

        assert_empty offenders, 'measured counts belong in code comments/docs, not in shipped descriptions'
      end

      # Descriptions and input schemas of every tool go to the LLM with each request of a chat, before
      # the question is even read. The budget turns growth into a decision rather than a drift.
      TOOL_CONTEXT_BUDGET = 12_500
      private_constant :TOOL_CONTEXT_BUDGET

      test 'the tool definitions stay within their context budget' do
        locales.each do |locale|
          size = ALL_TOOLS.sum { |tool| tool.description(locale:).size + tool.input_schema(locale:).to_json.size }

          assert_operator size, :<=, TOOL_CONTEXT_BUDGET, "#{locale}: #{size} characters of tool descriptions and input schemas"
        end
      end

      # A limit parameter's default belongs in the schema as a JSON Schema `default` -- that is where
      # Base#limit_from reads it at runtime AND the client reads it up front. Without it, limit_from
      # falls to an error rather than to nil.to_i == 0, but only at call time: this assertion pulls
      # that forward to test time and prevents the value from migrating back into #call as a literal.
      test 'every tool with a limit declares its default in the schema' do
        with_limit = ALL_TOOLS.select { |tool| tool.input_schema.dig(:properties, :limit).present? }
        offenders = with_limit.reject { |tool| tool.default_limit.is_a?(Integer) }

        assert_empty offenders.map(&:tool_name), 'limit property must carry an integer JSON-Schema default'
      end

      # A limit of 0 is the second half of the same trap as a missing default: the call succeeds, the
      # hit list is empty, and that is indistinguishable from the result "nothing found" -- exactly
      # the reasoning with which Base#limit_from raises on a missing default. An LLM client that
      # computes a limit does hit 0 (or a negative number).
      #
      # The boundary belongs in the SCHEMA and not in #call: there the mcp gem rejects it with an
      # error message before the tool runs, and the client sees the rule up front.
      test 'every tool with a limit declares a lower bound of at least one' do
        with_limit = ALL_TOOLS.select { |tool| tool.input_schema.dig(:properties, :limit).present? }

        assert_operator with_limit.size, :>, 0, 'expected some tools to take a limit'

        offenders = with_limit.reject { |tool| tool.input_schema.dig(:properties, :limit, :minimum).to_i >= 1 }

        assert_empty offenders.map(&:tool_name), 'limit property must declare minimum: 1 -- limit 0 returns an empty list that reads like "nothing found"'
      end

      # tool_name and description_key were the same, doubly declared string in every tool. After the
      # unification Base#description_key derives it -- this assertion pins that a tool without a
      # declaration of its own still finds its locale entry.
      test 'description_key defaults to the tool_name' do
        ALL_TOOLS.each do |tool|
          assert_equal tool.tool_name, tool.description_key, "#{tool.tool_name} resolves an unexpected description_key"
        end
      end

      # The argument descriptions used to sit as German literals in the Ruby code and were thereby
      # the only client-visible texts of the server that could not be translated. Checked over the
      # registry and both locales, so a new argument cannot get through without a locale entry: the
      # mistake is not recognisable from the result, because "translation missing: ..." stands in the
      # place of a description and an LLM reads it as one.
      test 'every tool argument description resolves in every locale' do
        offenders = []

        ALL_TOOLS.each do |tool|
          locales.each do |locale|
            schema_descriptions(tool.input_schema(locale:)).each do |path, description|
              offenders << "#{locale}.#{tool.tool_name}.#{path}" if description.blank? || description.include?('translation missing')
            end
          end
        end

        assert_empty offenders
      end

      # A text taken over from the OpenAPI document describes the REST route, whose deepObject
      # parameters read time[in][min]=...; a tool takes the same value as a JSON object.
      test 'no tool argument description shows the REST query-string syntax' do
        offenders = ALL_TOOLS.flat_map do |tool|
          locales.flat_map do |locale|
            schema_descriptions(tool.input_schema(locale:)).filter_map { |path, text| "#{locale}.#{tool.tool_name}.#{path}" if text.match?(/\w\[\w+\]\S*=/) }
          end
        end

        assert_empty offenders
      end

      # The schema cache hung off ONE slot (@input_schema ||=) and thereby froze the language to that
      # of the first access in the process -- which language a worker served depended on which
      # request hit it first. Both are checked: that the language takes effect and that caching still
      # happens (building costs the OpenAPI DocumentBuilder).
      test 'a tool schema is built per locale and cached per locale' do
        tool = DataCycleCore::Mcp::Tools::SearchContents

        assert_not_equal(
          tool.input_schema(locale: :de).dig(:properties, :query, :description),
          tool.input_schema(locale: :en).dig(:properties, :query, :description)
        )
        assert_same tool.input_schema(locale: :de), tool.input_schema(locale: :de)
        assert_not_same tool.input_schema(locale: :de), tool.input_schema(locale: :en)
      end

      # Names of import sources, trees and regions of ONE installation: in a shipped text they are
      # wrong for every other installation, and unnoticed at that, because nothing matches there.
      INSTANCE_MARKERS = /Feratel|Bergfex|Kategoriebaum|Vorarlberg/
      private_constant :INSTANCE_MARKERS

      # Instance knowledge belongs in the instance: :mcp: :instance_notes:, endpoint descriptions.
      test 'no shipped text claims facts about one installation' do
        offenders = locales.flat_map do |locale|
          shipped_texts(I18n.t('mcp', locale:)).filter_map { |path, text| "#{locale}.#{path}" if text.match?(INSTANCE_MARKERS) }
        end

        assert_empty offenders, 'instance-specific names belong in the instance, not in a shipped text'
      end

      # Descriptions must not fix a language the code does not keep to: a tool falling back to the
      # literal 'de' while its description promises the session language silently answers an 'en'
      # mount from the German index. Checked over the registry, because the same mistake can recur in
      # every tool with a language argument.
      #
      # The fallback is argument -> mount (context[:locale]) -> I18n.default_locale: a fixed value
      # in the gem is a silent false assumption on every
      # differently configured instance -- the query then runs against the index of a language the
      # endpoint does not carry and returns too few hits without erroring. That is why the pattern
      # catches every locale source, not only the argument.
      test 'no tool falls back to a hardcoded language' do
        offenders = ALL_TOOLS.select do |tool|
          # The source file from the class itself rather than through an assembled path: that would
          # hang on the directory location of the dummy app's Rails.root and break at the first move.
          source = File.read(tool.instance_method(:call).source_location.first)
          source.match?(/\[:locale\][^\n]*\|\|\s*['"][a-z]{2}['"]/)
        end

        assert_empty offenders.map(&:tool_name), 'locale fallbacks belong on the mount language or I18n.default_locale, not on a literal'
      end

      # The tools that announce a write. A guard rather than a second list: the read case is the
      # DEFAULT (Tools::Publication::DEFAULT_ANNOTATIONS), so a new writing tool without its own declaration
      # announces itself as read-only -- which invites a client to call it unasked. Entered here, a
      # third one has to pass a reviewer. list_writable_attributes is deliberately absent although it
      # ships with the write tools: it only reads.
      WRITING_TOOLS = [
        DataCycleCore::Mcp::Tools::CreateContent,
        DataCycleCore::Mcp::Tools::UpdateContent
      ].freeze
      private_constant :WRITING_TOOLS

      test 'only the writing tools are annotated as writing' do
        writing = ALL_TOOLS.reject { |tool| tool.annotations[:read_only_hint] }

        assert_equal WRITING_TOOLS.map(&:tool_name).sort, writing.map(&:tool_name).sort
      end

      # The declaration is worthless if to_mcp_tool drops it on the way to MCP::Tool -- the seam at
      # which the transport silently discarded its headers. update_content, because it is the tool
      # whose hints differ from the gem's own defaults in both directions.
      test 'annotations and the output schema reach the published tool' do
        published = DataCycleCore::Mcp::Tools::UpdateContent.to_mcp_tool(description: 'Test').to_h

        assert_equal(
          { destructiveHint: true, idempotentHint: true, openWorldHint: false, readOnlyHint: false },
          published[:annotations]
        )
        # The envelope is worth nothing to a client that is not told about it: outputSchema is how
        # tools/list announces it, and BaseTest's envelope assertion would stay green without it.
        assert_equal ['ok', 'data'], published.dig(:outputSchema, :required)
      end

      private

      # The node describing the shape of ONE value: for a scalar the property itself, for an array
      # its items -- and for classification_alias_id_groups (an array of arrays) the items two levels
      # down. to_h so that an array without items does not abort here with a NoMethodError but is
      # reported as a violation.
      def value_schema(property)
        schema = property
        schema = schema[:items].to_h while schema[:type] == 'array'
        schema
      end

      # A tool that exists only for the uuid tests: it declares format: 'uuid' at every level it
      # occurs at in real schemas, plus a counter-check without the declaration.
      def uuid_format_probe_tool
        Class.new(DataCycleCore::Mcp::Tools::Base) do
          self.tool_name = 'uuid_format_probe'
          input_schema do
            {
              type: 'object',
              properties: {
                id: { type: 'string', format: 'uuid' },
                ids: { type: 'array', items: { type: 'string', format: 'uuid' } },
                id_groups: { type: 'array', items: { type: 'array', items: { type: 'string', format: 'uuid' } } },
                nested: { type: 'object', properties: { id: { type: 'string', format: 'uuid' } } },
                name: { type: 'string' }
              }
            }
          end
        end
      end

      # { "properties.path" => description } across the whole schema, items and nested objects
      # included -- search_contents' attribute condition sits two levels down.
      def schema_descriptions(node, path = [], out = {})
        return out unless node.is_a?(Hash)

        out[path.join('.')] = node[:description] if node.key?(:description) && path.any?
        node[:properties]&.each { |name, child| schema_descriptions(child, path + [name], out) }
        schema_descriptions(node[:items], path + ['items'], out)

        out
      end

      # [["tools.search_contents.description", "..."], ...] for every string below node.
      def shipped_texts(node, path = [])
        return [[path.join('.'), node]] if node.is_a?(String)
        return [] unless node.is_a?(Hash)

        node.flat_map { |key, child| shipped_texts(child, path + [key]) }
      end
    end
  end
end
