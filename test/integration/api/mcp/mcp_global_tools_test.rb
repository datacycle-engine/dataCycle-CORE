# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Api
    module Mcp
      # Functional tests for the GlobalServer tools: proves that tools/call and resources/read
      # return correct data derived from real content/endpoints, not just a 200 -- complements
      # mcp_global_authorization_test.rb, which only proves the access boundary.
      class McpGlobalToolsTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
        include DataCycleCore::McpTestHelper

        before(:all) do
          DataCycleCore::Thing.delete_all

          @user = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
          @user.update!(access_token: SecureRandom.hex) if @user.access_token.blank?

          @content1 = create_content('Artikel', { name: 'MCP Global Test Alpha' }, @user)
          @content2 = create_content('Artikel', { name: 'MCP Global Test Beta' }, @user)

          @concept_scheme = DataCycleCore::ConceptScheme.find_by(name: 'Tags')

          @endpoint = DataCycleCore::StoredFilter.create!(
            name: 'mcp global tools test',
            user_id: @user.id,
            api: true,
            parameters: [{ 'c' => 'd', 't' => 'template_names', 'v' => ['Artikel'] }]
          )
        end

        # initialize is the only call that delivers the server instructions (tools/list does not,
        # tools/call does not). Without this test a bug in the instructions assembly -- a missing
        # interpolation, say -- would surface only when a real client connects, because no other call
        # touches the field. Here it additionally runs through the real transport rather than only
        # through the constructor as in the unit test.
        test 'initialize delivers the server instructions for the instance-wide scope' do
          jsonrpc_post(
            'initialize',
            { 'protocolVersion' => '2025-06-18', 'capabilities' => {}, 'clientInfo' => { 'name' => 'mcp-test-client', 'version' => '1' } },
            token: @user.access_token
          )

          assert_response :success

          instructions = response.parsed_body.dig('result', 'instructions')

          assert_predicate instructions, :present?
          assert_includes instructions, DataCycleCore::Mcp::Translations.t('instructions.global', locale: I18n.default_locale)
          assert_includes instructions, DataCycleCore::Mcp::Translations.t('instructions.read_only', locale: I18n.default_locale)
          assert_not_includes instructions, 'translation missing'
        end

        # prompts/list and prompts/get bypass tools/call -- a bug in the prompt assembly (a missing
        # interpolation, say) would otherwise surface only when a user picks the prompt in the
        # client. Here it runs through the real transport rather than only through the constructor.
        test 'prompts/list and prompts/get deliver a usable prompt through the transport' do
          jsonrpc_post('prompts/list', {}, token: @user.access_token)

          assert_response :success
          assert_includes response.parsed_body.dig('result', 'prompts').pluck('name'), 'inventory_question'

          jsonrpc_post(
            'prompts/get',
            { 'name' => 'inventory_question', 'arguments' => { 'question' => 'Wie viele Artikel gibt es?' } },
            token: @user.access_token
          )

          assert_response :success

          message = response.parsed_body.dig('result', 'messages', 0)

          assert_equal 'user', message['role']
          assert_includes message.dig('content', 'text'), 'Wie viele Artikel gibt es?'
          assert_not_includes message.dig('content', 'text'), 'translation missing'
        end

        # The write prompt must not stand in the selection list without the write tools.
        test 'prompts/list hides the write prompt while write_enabled is off' do
          jsonrpc_post('prompts/list', {}, token: @user.access_token)

          assert_not_includes response.parsed_body.dig('result', 'prompts').pluck('name'), 'write_content'
        end

        test 'get_content returns a known content by id' do
          result = call_tool('get_content', { 'id' => @content1.id })

          assert_equal @content1.id, result['@id']
        end

        test 'list_endpoints lists the saved search created by the calling user' do
          result = call_tool('list_endpoints', { 'search' => @endpoint.name })

          assert_includes result['endpoints'].pluck('id'), @endpoint.id
        end

        # The saved searches the backend lists: a release for the API does not matter, the search
        # history does not count, and another user's search counts only once it is shared.
        test 'list_endpoints lists the saved searches the backend lists for the user' do
          admin = DataCycleCore::User.find_by(email: 'admin@datacycle.at')
          unreleased = DataCycleCore::StoredFilter.create!(name: 'mcp global tools saved search', user_id: @user.id, api: false)
          history = DataCycleCore::StoredFilter.create!(user_id: @user.id, api: false)
          foreign = DataCycleCore::StoredFilter.create!(name: 'mcp global tools foreign search', user_id: admin.id, api: true)

          ids = call_tool('list_endpoints', { 'limit' => 100 })['endpoints'].pluck('id')

          assert_includes ids, unreleased.id
          assert_not_includes ids, history.id
          assert_not_includes ids, foreign.id

          foreign.update!(shared_users: [@user])

          assert_includes call_tool('list_endpoints', { 'search' => foreign.name })['endpoints'].pluck('id'), foreign.id
        end

        # Without "Meine Auswahl", whose id the endpoint mount does not serve (Collection.by_id_or_slug).
        test 'list_endpoints lists the watch lists the backend lists for the user' do
          admin = DataCycleCore::User.find_by(email: 'admin@datacycle.at')
          own = DataCycleCore::WatchList.create!(full_path: 'mcp global tools watch list', user_id: @user.id)
          foreign = DataCycleCore::WatchList.create!(full_path: 'mcp global tools foreign watch list', user_id: admin.id)
          my_selection = DataCycleCore::WatchList.my_selection.find_or_create_by!(user_id: @user.id) { |w| w.full_path = 'Meine Auswahl' }

          ids = call_tool('list_endpoints', { 'limit' => 100 })['endpoints'].pluck('id')

          assert_includes ids, own.id
          assert_not_includes ids, foreign.id
          assert_not_includes ids, my_selection.id
        end

        # An instance can publish hundreds of endpoints; unpaged, every call put all of them into the
        # client's context. count keeps the total visible beside the page.
        test 'list_endpoints pages by limit, narrows by search and reports the total' do
          other = DataCycleCore::StoredFilter.create!(name: 'mcp global tools other', user_id: @user.id, api: true, language: ['de'])

          paged = call_tool('list_endpoints', { 'limit' => 1 })

          assert_equal 1, paged['endpoints'].size
          assert_operator paged['count'], :>=, 2

          found = call_tool('list_endpoints', { 'search' => 'mcp global tools other' })

          assert_equal [other.id], found['endpoints'].pluck('id')
          assert_equal 1, found['count']
        end

        # On the global mount the endpoint is the only choice a client makes before it knows anything
        # about the contents -- with id and name alone it guesses from the name. Both are checked:
        # that the maintained values arrive, and that an unmaintained field is ABSENT rather than
        # standing there empty ("not maintained" has to stay distinguishable from "maintained and
        # empty", or a client reads the empty facet list as "this endpoint has no facets" -- it has
        # them, list_facets merely derives them there).
        test 'list_endpoints delivers the maintained description and curation, and omits what is unmaintained' do
          bare = call_tool('list_endpoints', { 'search' => @endpoint.name })['endpoints'].detect { |e| e['id'] == @endpoint.id }

          assert_not bare.key?('description'), 'an unmaintained description must not produce a field'
          assert_not bare.key?('concept_schemes'), 'uncurated facets must not produce a field'

          described = DataCycleCore::StoredFilter.create!(
            name: 'mcp global tools test described',
            user_id: @user.id,
            api: true,
            description: '<p>Touren &amp; Wanderwege</p><p>des Landes.</p>',
            language: ['de'],
            concept_scheme_ids: [@concept_scheme.id],
            parameters: [{ 'c' => 'd', 't' => 'template_names', 'v' => ['Artikel'] }]
          )

          entry = call_tool('list_endpoints', { 'search' => described.name })['endpoints'].detect { |e| e['id'] == described.id }

          assert_equal 'Touren & Wanderwege des Landes.', entry['description'], 'markup does not belong in the response'
          assert_equal ['de'], entry['language']
          assert_equal [@concept_scheme.name], entry['concept_schemes']
        end

        test 'get_schema returns the real schema of a known template' do
          result = call_tool('get_schema', { 'template' => 'Artikel' })

          assert_equal 'Artikel', result['title']
        end

        test 'get_schema without a template lists the available templates' do
          result = call_tool('get_schema', {})

          assert_includes result['templates'], 'Artikel'
        end

        # The shared base_query tools on the global mount: the same code as on the endpoint server,
        # only with Mcp::BackendScope as the result space (see Servers::Base::SCOPED_TOOLS).
        test 'search_contents searches instance-wide and reports the real total' do
          result = call_tool('search_contents', {})

          assert_equal 2, result['count']
          assert_includes result['items'].pluck('id'), @content1.id
        end

        test 'search_contents applies its filters instance-wide instead of returning everything' do
          result = call_tool('search_contents', { 'query' => 'Alpha' })

          assert_equal 1, result['count']
          assert_equal [@content1.id], result['items'].pluck('id')
        end

        test 'list_facets derives the concept schemes from the visible contents when there is no endpoint' do
          concept = @concept_scheme.concepts.first
          create_content('Artikel', { name: 'MCP Global Facet', tags: [concept.id] }, @user)

          result = call_tool('list_facets', {})

          assert_includes result['schemes'].pluck('id'), @concept_scheme.id
        end

        test 'list_templates reports the templates present instance-wide' do
          result = call_tool('list_templates', {})

          assert_includes result['templates'].pluck('template_name'), 'Artikel'
        end

        # Mcp::QueryLog through the transport of both mounts: an activity per call, hung off the
        # endpoint on the endpoint mount as the REST logging does.
        test 'a tool call is logged as an activity of the calling user' do
          call_tool('search_contents', { 'query' => 'Alpha' })
          jsonrpc_post('tools/call', { 'name' => 'search_contents', 'arguments' => {} }, token: @user.access_token, endpoint_id: @endpoint.id)

          endpoint_entry, global_entry = @user.activities.where(activity_type: DataCycleCore::Mcp::QueryLog::ACTIVITY_TYPE).order(created_at: :desc).first(2)

          assert_equal({ 'tool' => 'search_contents', 'arguments' => { 'query' => 'Alpha' }, 'count' => 1 }, global_entry.data.slice('tool', 'arguments', 'count'))
          assert_nil global_entry.activitiable
          assert_equal @endpoint.id, endpoint_entry.activitiable_id
        end

        test 'resources/read returns the schema of a template via the schema_template resource' do
          jsonrpc_post('resources/read', { 'uri' => 'datacycle://schema/Artikel' }, token: @user.access_token)

          assert_response :success
          schema = JSON.parse(response.parsed_body.dig('result', 'contents', 0, 'text'))

          assert_equal 'Artikel', schema['title']
        end

        # This resource's endpoint scope hangs off :collection, not off :base_query -- the latter
        # exists on both mounts since the shared tools. Tied to :base_query, the resource would return
        # only the templates WITH contents instance-wide (here: 'Artikel' alone) and thereby a
        # different answer than get_schema gives to the same question.
        test 'resources/read on the schema index lists the same instance-wide templates as get_schema' do
          jsonrpc_post('resources/read', { 'uri' => 'datacycle://schema' }, token: @user.access_token)

          assert_response :success
          index = JSON.parse(response.parsed_body.dig('result', 'contents', 0, 'text'))

          assert_includes index['templates'], 'Artikel'
          assert_equal call_tool('get_schema', {})['templates'].sort, index['templates'].sort
        end

        # A mistyped parameter name must not act like "no filter": search_contents answered with the
        # total that way, and as an answer to a filtered question that is a massively inflated number.
        # The singular is the realistic case -- the plural is what sits in the schema.
        test 'an unknown argument is rejected instead of silently ignored' do
          jsonrpc_post('tools/call', { 'name' => 'search_contents', 'arguments' => { 'template_name' => 'Artikel' } }, token: @user.access_token)

          assert_response :success
          assert_predicate response.parsed_body.dig('result', 'isError'), :present?
          assert_includes response.parsed_body.dig('result', 'content', 0, 'text'), 'template_name'
        end

        # Counter-check to the test above: the correct name still filters.
        test 'the declared plural argument still filters' do
          result = call_tool('search_contents', { 'template_names' => ['Artikel'] })

          assert_equal ['Artikel'], result.dig('applied_filters', 'template_names')
        end

        # An attribute condition without in/not_in filters nothing -- previously the total came back
        # while applied_filters named the attribute.
        test 'an attribute condition without a comparison is rejected' do
          jsonrpc_post(
            'tools/call',
            { 'name' => 'search_contents', 'arguments' => { 'attributes' => [{ 'attribute' => 'bookable' }] } },
            token: @user.access_token
          )

          assert_response :success
          assert_predicate response.parsed_body.dig('result', 'isError'), :present?
        end

        # On a scoped find, the message ActiveRecord phrases contains the WHERE condition including
        # the template whitelist. At the same place the REST API answers only with "not found".
        #
        # What is expected is the TRANSLATED text in the mount's language, not the English literal:
        # since the locale pass-through in Tools::Base the error message follows the same language as
        # the tool descriptions. A literal here would have bound the check to the instance's default
        # language -- and the core of the test is that the query does NOT get through anyway.
        test 'a content id that does not exist does not leak the query behind it' do
          jsonrpc_post('tools/call', { 'name' => 'get_content', 'arguments' => { 'id' => SecureRandom.uuid } }, token: @user.access_token)

          assert_response :success
          text = response.parsed_body.dig('result', 'content', 0, 'text')

          assert_includes text, I18n.t('exceptions.active_record/record_not_found', locale: I18n.default_locale)
          assert_not_includes text, 'WHERE'
          assert_not_includes text, 'template_name'
        end

        # list_facets is the discovery for facet_values, which demands the tree under the name
        # classification_tree_label_id (from the OpenAPI route); the argument's description names
        # list_facets' id as its source instead of the response carrying the id twice.
        test 'facet_values takes the id list_facets names' do
          scheme = call_tool('list_facets', {})['schemes'].first

          assert_not scheme.key?('classification_tree_label_id')
          assert_predicate call_tool('facet_values', { 'classification_tree_label_id' => scheme['id'] })['values'], :present?
          assert_includes DataCycleCore::Mcp::Tools::FacetValues.input_schema.dig(:properties, :classification_tree_label_id, :description), 'list_facets'
        end

        # On the global mount there is no endpoint describe_endpoint could describe -- the result
        # space is what the user sees in the backend. It therefore gets no invented name but
        # scope: 'global': a name would be indistinguishable from that of a real endpoint, and a
        # client would report it as the source of its numbers.
        test 'describe_endpoint profiles the instance-wide result space as a scope, not as an endpoint' do
          result = call_tool('describe_endpoint', {})

          assert_equal 'global', result.dig('endpoint', 'scope')
          assert_nil result.dig('endpoint', 'name')
          assert result.dig('endpoint', 'queryable_here')
          assert_equal call_tool('list_templates', {})['templates'], result['templates']
          assert_equal DataCycleCore::Mcp::Servers::GlobalServer::TOOLS.map(&:tool_name), result['tools'].pluck('tool')
        end

        # With an endpoint_id the same mount answers the question that follows list_endpoints ("which
        # endpoint suits my question"), which deliberately measures no content volumes.
        # queryable_here is false there: search_contents and friends keep running instance-wide here,
        # not over the described endpoint -- without that flag a client would subsequently report
        # numbers from the wrong one.
        test 'describe_endpoint profiles a single endpoint by id, but marks it as not queryable here' do
          result = call_tool('describe_endpoint', { 'endpoint_id' => @endpoint.id })

          assert_equal @endpoint.id, result.dig('endpoint', 'id')
          assert_not result.dig('endpoint', 'queryable_here')
          assert_equal ['Artikel'], result['templates'].pluck('template_name')
          assert_not result.key?('instructions'), 'the instructions belong to this mount, not to the described endpoint'
        end

        test 'describe_endpoint profiles a saved search without an API release' do
          unreleased = DataCycleCore::StoredFilter.create!(name: 'mcp global tools unreleased', user_id: @user.id, api: false, parameters: @endpoint.parameters)

          assert_equal 2, call_tool('describe_endpoint', { 'endpoint_id' => unreleased.id })['content_count']
        end

        # Open WebUI drops the initialize result, so this call is the only way the server instructions
        # -- instance notes included -- reach its model.
        test 'describe_endpoint carries the server instructions initialize delivers' do
          jsonrpc_post(
            'initialize',
            { 'protocolVersion' => '2025-06-18', 'capabilities' => {}, 'clientInfo' => { 'name' => 'mcp-test-client', 'version' => '1' } },
            token: @user.access_token
          )

          assert_equal response.parsed_body.dig('result', 'instructions'), call_tool('describe_endpoint', {})['instructions']
        end

        test 'search_contents sorts by an attribute of a template that entered the scope after the template counts were measured' do
          call_tool('list_templates', {})
          create_content('Audio', { name: 'MCP Global Test Audio' }, @user)

          result = call_tool_envelope('search_contents', { 'sort' => { 'attribute' => 'contentSize' } })

          assert_nil result['errors']
          assert result['ok']
        end
      end
    end
  end
end
