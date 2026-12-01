# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Api
    module V4
      module Mcp
        # Functional tests for the SingleEndpointServer tools: proves that tools/call returns
        # correct data derived from real content/classifications, not just a 200 -- complements
        # mcp_authorization_test.rb, which only proves the access boundary. search_contents has suites
        # of its own: mcp_search_contents_test.rb, mcp_search_contents_applied_filters_test.rb and
        # mcp_place_test.rb; list_facets and facet_values have mcp_facets_test.rb.
        class McpToolsTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
          include DataCycleCore::McpEndpointTestHelper

          test 'get_content returns a known content by id' do
            result = call_tool('get_content', { 'id' => @content1.id })

            assert_equal @content1.id, result['@id']
          end

          test 'get_content with an unknown id returns a mapped errors[] payload, not a generic internal error' do
            body = call_tool_raw('get_content', { 'id' => SecureRandom.uuid })

            assert body.dig('result', 'isError')
            assert_predicate body.dig('result', 'structuredContent', 'errors', 0, 'title'), :present?
          end

          test 'list_attributes lists advanced-search attributes with their type and label' do
            result = call_tool('list_attributes', {})

            entry = result['attributes'].find { |a| a['attribute'] == 'alternativeHeadline' }

            assert_not_nil entry, "expected alternativeHeadline in #{result['attributes']}"
            assert_equal 'string', entry['type']
            assert_predicate entry['label'], :present?
          end

          test 'list_attributes exposes the unit of a numeric attribute so values can be converted before filtering' do
            # Without a unit a numeric filter is not safely usable: the stored value is in the
            # property's unit (pixels here, metres for tours) while the user asks in another unit
            # ("under 15 km"). A client without a unit passes the number unconverted and gets 0 hits.
            attributes = DataCycleCore::Mcp::AttributeFilter.new.available(['Video'])
            entry = attributes.find { |a| a[:attribute] == 'width' }

            assert_not_nil entry, "expected width in #{attributes}"
            assert_equal 'pixel', entry[:unit]
          end

          test 'list_attributes omits a label that is an i18n key hash instead of leaking the raw hash' do
            # Overlay properties carry { key:, key_suffix: } as their label; resolving that needs a
            # content instance, which the discovery does not have.
            attributes = DataCycleCore::Mcp::AttributeFilter.new.available

            assert(attributes.none? { |a| a[:label].is_a?(::Hash) }, 'expected no Hash labels in the discovery payload')
          end

          test 'list_templates lists the templates present in the endpoint with their counts' do
            # Without this discovery the TYPE of a content is guesswork: a client cannot see that a
            # type named by the user (e.g. FoodEstablishment) is absent from the endpoint and that the
            # fact is modelled as a category instead.
            mixed_endpoint = DataCycleCore::StoredFilter.create!(
              name: 'mcp list templates test',
              user_id: @creator.id,
              api: true,
              parameters: [{ 'c' => 'd', 't' => 'template_names', 'v' => ['Artikel', 'Bild', 'Organization', 'Webpage'] }]
            )
            create_content('Bild', { name: 'MCP Template Image' }, @creator)
            create_content('Organization', { name: 'MCP Template Organization' }, @creator)
            create_content('Webpage', { name: 'MCP Template Webpage' }, @creator)

            result = call_tool('list_templates', {}, endpoint_id: mixed_endpoint.id)
            counts = result['templates'].to_h { |t| [t['template_name'], t['count']] }

            assert_includes counts.keys, 'Artikel'
            assert_includes counts.keys, 'Bild'
            assert_operator counts['Artikel'], :>, 0
            # Descending by count -- the endpoint's load-bearing types come first.
            assert_equal counts.values.sort.reverse, counts.values
            # A template the endpoint does not carry is absent from the list (rather than having
            # count 0): that is exactly what makes "this type is not modelled here" recognisable.
            assert_not_includes counts.keys, 'Video'

            # The schema.org types map a user's "images" onto the instance's own template name; the
            # dcls: entry would only repeat that name, and so would the types of a template named
            # after one of them -- unless schema.org lacks that name, as it lacks Webpage (it has WebPage).
            types = result['templates'].to_h { |t| [t['template_name'], t['schema_types']] }

            assert_includes types['Bild'], 'ImageObject'
            assert_empty types.values.flatten.grep(/\Adcls:/)
            assert types.key?('Organization')
            assert_nil types['Organization']
            assert_includes types['Webpage'], 'CreativeWork'
          end

          # A cached count can be a day old, and a client can only qualify a number whose age it sees.
          # search_contents reads the cached template names, but counts live.
          test 'the tools reporting cached counts say when they were measured, search_contents does not' do
            tools = ['describe_endpoint', 'list_details', 'list_templates', 'list_facets']
            measured_at = travel_to(10.minutes.ago.change(usec: 0)) do
              tools.each { |tool| call_tool(tool, {}) }
              Time.current
            end

            tools.each { |tool| assert_equal measured_at.iso8601, call_tool_envelope(tool, {})['measured_at'], tool }
            assert_not call_tool_envelope('search_contents', {}).key?('measured_at')
          end

          # Without an argument describe_endpoint describes the endpoint the client is attached to --
          # it cannot name it at all, it knows only the URL it is connected under.
          test 'describe_endpoint without arguments profiles the endpoint of this mount' do
            result = call_tool('describe_endpoint', {})

            assert_equal @endpoint.id, result.dig('endpoint', 'id')
            assert result.dig('endpoint', 'queryable_here')
            assert_equal call_tool('list_templates', {})['templates'], result['templates']
            assert_equal DataCycleCore::Mcp::Servers::SingleEndpointServer::TOOLS.map(&:tool_name), result['tools'].pluck('tool')
            assert_includes result['instructions'], @endpoint.name
          end

          # A conversation carries describe_endpoint's profile from its first call to its end, so its
          # details keep what is measured; the templates, api_names and tools behind them come from
          # list_details, out of the same measurement.
          test 'describe_endpoint reports what the details measure, list_details the lists behind them' do
            profile = call_tool('describe_endpoint', {})['details']
            details = call_tool('list_details', {})['details']

            assert_predicate details, :present?
            assert_equal(profile, details.map { |entry| entry.except('api_names', 'templates', 'tools') })
            assert_equal [['Artikel']], details.pluck('templates').uniq
          end

          test 'list_details answers the one detail asked for' do
            first = call_tool('list_details', {})['details'].first

            assert_equal [first], call_tool('list_details', { 'detail' => first['detail'] })['details']
          end

          # A FOREIGN endpoint named by id is described but is not queryable from this mount:
          # search_contents and friends keep running over the result space of THIS server. Without
          # queryable_here a client reads the profile as a promise and subsequently reports numbers
          # from the wrong endpoint.
          test 'describe_endpoint profiles a foreign endpoint by id and marks it as not queryable here' do
            foreign = DataCycleCore::StoredFilter.create!(
              name: 'mcp describe endpoint foreign',
              user_id: @creator.id,
              api: true,
              parameters: [{ 'c' => 'd', 't' => 'template_names', 'v' => ['Bild'] }]
            )
            create_content('Bild', { name: 'MCP Describe Endpoint Image' }, @creator)

            result = call_tool('describe_endpoint', { 'endpoint_id' => foreign.id })

            assert_equal foreign.id, result.dig('endpoint', 'id')
            assert_not result.dig('endpoint', 'queryable_here')
            assert_equal ['Bild'], result['templates'].pluck('template_name')
          end

          # Only what the user would be allowed to query is describable (the gate of the endpoint
          # mount). A saved search the user may not open becomes an error response and not, silently,
          # the profile of its own mount -- that would look like an answer to the question asked.
          test 'describe_endpoint rejects an endpoint the user may not query' do
            foreign = DataCycleCore::StoredFilter.create!(name: 'mcp describe endpoint private', user_id: @creator.id, api: false)
            body = without_permission(@creator, :show, DataCycleCore::StoredFilter, id: foreign.id) { call_tool_raw('describe_endpoint', { 'endpoint_id' => foreign.id }) }

            assert body.dig('result', 'isError')
          end

          # The SINGULAR id was a bigger gap than the alias ids search_contents rejects
          # (mcp_search_contents_test.rb): it comes with format: 'uuid' from the OpenAPI document and
          # therefore counted as declared -- but the mcp gem does not validate format, so it got
          # through unchecked (the same held for all seven path parameters).
          test 'get_content rejects an id that is not a uuid' do
            body = call_tool_raw('get_content', { 'id' => 'wandern' })

            assert body.dig('result', 'isError')
            assert_includes body.dig('result', 'content', 0, 'text'), '"parameter":"id"'
          end

          # The bug behind it: the discovery did not distinguish "no restriction" from "restricted to
          # nothing". An endpoint without contents returned [] as its template list, the scope fell
          # away and the discovery ran instance-wide -- the client was told attributes that do not
          # exist here and could not tell them from real ones.
          test 'list_attributes reports nothing for an empty endpoint instead of falling back to the whole instance' do
            empty_endpoint = DataCycleCore::StoredFilter.create!(
              name: 'mcp empty endpoint attributes test',
              user_id: @creator.id,
              api: true,
              parameters: [{ 'c' => 'd', 't' => 'template_names', 'v' => ['Person'] }]
            )

            assert_empty call_tool('list_attributes', {}, endpoint_id: empty_endpoint.id)['attributes'],
                         'ein leerer Endpoint darf nicht die instanzweite Attributliste ausliefern'
            assert_predicate call_tool('list_attributes', {})['attributes'], :present?, 'the populated endpoint still returns its attributes'
          end

          test 'resources/read returns the schema of a template present in this endpoint' do
            jsonrpc_post('resources/read', { 'uri' => 'datacycle://schema/Artikel' }, token: @creator.access_token, endpoint_id: @endpoint.id)

            assert_response :success
            schema = JSON.parse(response.parsed_body.dig('result', 'contents', 0, 'text'))

            assert_equal 'Artikel', schema['title']
          end

          test 'resources/read on the schema index scopes templates to the endpoint' do
            jsonrpc_post('resources/read', { 'uri' => 'datacycle://schema' }, token: @creator.access_token, endpoint_id: @endpoint.id)

            assert_response :success
            index = JSON.parse(response.parsed_body.dig('result', 'contents', 0, 'text'))

            assert_equal ['Artikel'], index['templates']
          end

          test 'resolve_concepts unions all name variants of a term and reports the real union count' do
            # The documented failure case: the same fact exists as several concepts. Here variant A
            # carries two contents, variant B two (one of them the same) and variant C none. The sum
            # of the individual counts would be 4 and the strongest single variant 2 -- the correct
            # answer is the union, 3. Precisely that difference used to be invisible.
            variant_a = build_concept(@concept_scheme, 'Mcp Diet Variant A')
            variant_b = build_concept(@concept_scheme, 'Mcp Diet Variant B')
            variant_c = build_concept(@concept_scheme, 'Mcp Diet Variant C')
            shared = create_content('Artikel', { name: 'MCP Diet Shared', tags: [variant_a.id, variant_b.id] }, @creator)
            create_content('Artikel', { name: 'MCP Diet Only A', tags: [variant_a.id] }, @creator)
            create_content('Artikel', { name: 'MCP Diet Only B', tags: [variant_b.id] }, @creator)

            result = call_tool('resolve_concepts', { 'term' => 'Mcp Diet Variant' })

            assert_equal 3, result['count']
            assert_equal 2, result['largest_single_variant_count']
            assert_equal [variant_a.id, variant_b.id].to_set, result['classification_alias_id_group'].to_set
            assert_not_includes result['classification_alias_id_group'], variant_c.id
            assert_not result.key?('searched_concept_schemes'), 'a filled group needs no list of the searched trees'

            empty_entry = result['concepts'].find { |c| c['id'] == variant_c.id }

            assert_not empty_entry['in_group']
            # Translated text rather than a literal: the exclusion reason follows the mount's language
            # like every other client-visible text (it used to stand as an English literal beside a
            # German warning in the same response).
            assert_equal DataCycleCore::Mcp::Translations.t('concept_resolver.excluded.empty'), empty_entry['excluded_reason']
            # Counter-check that the group can be passed through to search_contents unchanged.
            searched = call_tool('search_contents', { 'classification_alias_id_groups' => [result['classification_alias_id_group']] })

            assert_equal 3, searched['count']
            assert_includes searched['items'].pluck('id'), shared.id
          end

          # The term comes from an LLM and lands in an ILIKE pattern. Unescaped, '%' and '_' are
          # wildcards: term '%' returned the concepts of the whole endpoint as a group, with a union
          # count that looks like an answer. Measured against the dev instance, '%' thereby matched
          # 27,846 aliases instead of the 10 that really carry a percent sign in their name.
          test 'resolve_concepts treats wildcards in the term as literal characters' do
            literal = build_concept(@concept_scheme, 'Mcp Wildcard 100% Bio')
            other = build_concept(@concept_scheme, 'Mcp Wildcard Ordinary')
            create_content('Artikel', { name: 'MCP Wildcard Literal', tags: [literal.id] }, @creator)
            create_content('Artikel', { name: 'MCP Wildcard Other', tags: [other.id] }, @creator)

            result = call_tool('resolve_concepts', { 'term' => '%' })

            assert_not_includes result['concepts'].pluck('id'), other.id, "'%' must not act as a wildcard"
            assert_includes result['concepts'].pluck('id'), literal.id, "'%' must find the concept containing a percent sign"
          end

          test 'resolve_concepts drops a variant whose ancestor is already in the group' do
            # Parent AND child nodes in one group filter the same set (include_subtree) but read as
            # two conditions. The child node is excluded with a stated reason.
            parent = build_concept(@concept_scheme, 'Mcp Nested Term Parent')
            child = build_concept(@concept_scheme, 'Mcp Nested Term Child', parent_concept: parent)
            create_content('Artikel', { name: 'MCP Nested Child Content', tags: [child.id] }, @creator)

            result = call_tool('resolve_concepts', { 'term' => 'Mcp Nested Term' })

            assert_equal [parent.id], result['classification_alias_id_group']

            child_entry = result['concepts'].find { |c| c['id'] == child.id }

            assert_not child_entry['in_group']
            assert_includes child_entry['excluded_reason'], 'redundant'
          end

          # Created in tree order Small, Empty, Big, exact name: the limit used to cut in that order and
          # kept Small and Empty, the two matches the user cares least about. Empty has no name in the
          # session language, which must not rank it as an exact name.
          test 'resolve_concepts keeps the exact name and the most populated matches when it cuts' do
            small = build_concept(@concept_scheme, 'Mcp Rank Term Small')
            build_concept(@concept_scheme, 'Mcp Rank Term Empty').update_columns(name_i18n: {})
            big = build_concept(@concept_scheme, 'Mcp Rank Term Big')
            exact = build_concept(@concept_scheme, 'Mcp Rank Term')
            create_content('Artikel', { name: 'MCP Rank Small', tags: [small.id] }, @creator)
            2.times { |i| create_content('Artikel', { name: "MCP Rank Big #{i}", tags: [big.id] }, @creator) }
            create_content('Artikel', { name: 'MCP Rank Exact', tags: [exact.id] }, @creator)

            envelope = call_tool_envelope('resolve_concepts', { 'term' => 'mcp rank term', 'limit' => 2 })
            result = envelope['data']

            assert_equal [exact.id, big.id], result['concepts'].pluck('id')
            assert_equal [exact.id, big.id].to_set, result['classification_alias_id_group'].to_set
            assert_equal 4, result['match_count']
            assert result['concepts_truncated']
            assert_includes envelope['warnings'].to_a, DataCycleCore::Mcp::Translations.t('warnings.truncated_concepts', returned: 2, total: 4)
          end

          # The cut drops only matches without contents, which the group would not take: the list is
          # cut, group and count are complete.
          test 'resolve_concepts warns only when the cut drops a match the group would take' do
            populated = build_concept(@concept_scheme, 'Mcp Empty Cut Populated')
            2.times { |i| build_concept(@concept_scheme, "Mcp Empty Cut #{i}") }
            create_content('Artikel', { name: 'MCP Empty Cut', tags: [populated.id] }, @creator)

            without_empty = call_tool_envelope('resolve_concepts', { 'term' => 'Mcp Empty Cut', 'limit' => 2 })
            with_empty = call_tool_envelope('resolve_concepts', { 'term' => 'Mcp Empty Cut', 'limit' => 2, 'include_empty' => true })

            assert without_empty.dig('data', 'concepts_truncated')
            assert_equal [populated.id], without_empty.dig('data', 'classification_alias_id_group')
            assert_empty without_empty['warnings'].to_a
            assert_includes with_empty['warnings'].to_a, DataCycleCore::Mcp::Translations.t('warnings.truncated_concepts', returned: 2, total: 3)
          end

          test 'resolve_concepts reports an uncut list without a warning' do
            concept = build_concept(@concept_scheme, 'Mcp Uncut Term')
            create_content('Artikel', { name: 'MCP Uncut', tags: [concept.id] }, @creator)

            envelope = call_tool_envelope('resolve_concepts', { 'term' => 'Mcp Uncut Term' })

            assert_equal 1, envelope.dig('data', 'match_count')
            assert_not envelope.dig('data', 'concepts_truncated')
            assert_empty envelope['warnings'].to_a
          end

          # The resolver used to clamp a larger limit to 200 without saying so.
          test 'resolve_concepts rejects a limit above its maximum' do
            body = call_tool_raw('resolve_concepts', { 'term' => 'Mcp', 'limit' => DataCycleCore::Mcp::ConceptResolver::MAX_LIMIT + 1 })

            assert body.dig('result', 'isError')
            assert_includes body.dig('result', 'content', 0, 'text'), 'limit'
          end

          test 'resolve_concepts reports no count but a warning when nothing is filterable' do
            # The most dangerous case, because it produces a number that is too HIGH: every name match
            # is empty in this endpoint, so the group is []. count used to return the endpoint's total
            # -- "no match" turned into "every content carries the term", without an error message.
            # Counter-check below: precisely this group filters nothing away in search_contents, so an
            # empty group must never be passed on as a filter.
            build_concept(@concept_scheme, 'Mcp Unfilterable Term A')
            build_concept(@concept_scheme, 'Mcp Unfilterable Term B')

            envelope = call_tool_envelope('resolve_concepts', { 'term' => 'Mcp Unfilterable Term' })
            result = envelope['data']

            assert_empty result['classification_alias_id_group']
            assert_not result.key?('count'), "count may be absent for an empty group, was: #{result['count'].inspect}"
            # In the envelope and no longer in the payload: a client that reads only `data` would
            # have seen an empty group with no statement about it.
            assert_not result.key?('warning'), 'the empty-group warning belongs in the envelope'
            assert_includes envelope['warnings'].to_a, DataCycleCore::Mcp::ConceptResolver.empty_group_warning
            assert_includes result['searched_concept_schemes'], @concept_scheme.name, 'an empty group names the trees it searched'
            empty_entries = result['concepts'].select { |c| c['excluded_reason'] == DataCycleCore::Mcp::Translations.t('concept_resolver.excluded.empty') }

            assert_equal 2, empty_entries.size

            unfiltered = call_tool('search_contents', { 'classification_alias_id_groups' => [result['classification_alias_id_group']] })
            endpoint_total = call_tool('search_contents', {})

            assert_equal endpoint_total['count'], unfiltered['count']
          end

          # An imported concept can lack a name in the session language, and resolve_concepts finds it
          # by its internal name -- every tool naming it falls back to that name instead of null.
          test 'a concept without a name in the session language is named by its internal name' do
            concept = build_concept(@concept_scheme, 'Mcp Nameless Region')
            concept.update_columns(name_i18n: {})
            create_content('Artikel', { name: 'MCP Nameless Tagged', tags: [concept.id] }, @creator)

            resolved = call_tool('resolve_concepts', { 'term' => 'Mcp Nameless Region' })
            values = call_tool('facet_values', { 'classification_tree_label_id' => @concept_scheme.id })['values']
            filtered = call_tool('search_contents', { 'classification_alias_ids' => [concept.id] })

            assert_equal ['Mcp Nameless Region'], resolved['concepts'].pluck('name')
            assert_equal 'Mcp Nameless Region', values.detect { |value| value['id'] == concept.id }&.dig('name')
            assert_equal 'Mcp Nameless Region', filtered.dig('applied_filters', 'classification_groups', 0, 'concepts', 0, 'name')
          end
        end
      end
    end
  end
end
