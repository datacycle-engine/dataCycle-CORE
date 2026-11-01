# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Feature
    class ReusableEmbeddedIntegrationTest < ActionDispatch::IntegrationTest
      include Devise::Test::IntegrationHelpers
      include Engine.routes.url_helpers

      setup do
        @routes = Engine.routes
        @parent = DataCycleCore::TestPreparations.create_content(
          template_name: 'Embedded-Entity-Reusable',
          data_hash: {
            'name' => 'reusable-parent',
            'embedded_creative_work' => [
              { 'template_name' => 'Embedded-Creative-Work-Reusable', 'name' => 'flagged block', 'reusable' => true },
              { 'template_name' => 'Embedded-Creative-Work-Reusable', 'name' => 'unflagged block' },
              { 'template_name' => 'Embedded-Creative-Work-2', 'name' => 'other template block' }
            ]
          }
        )
        sign_in(User.find_by(email: 'tester@datacycle.at'))
      end

      def browse_embedded(definition = @parent.schema.dig('properties', 'embedded_creative_work'), content_id: nil, excluded: [], key: 'embedded_creative_work')
        post object_browser_show_path, xhr: true, as: :json, params: {
          content_id:,
          excluded:,
          definition:,
          editable: true,
          key: "thing[datahash][#{key}]",
          locale: 'de',
          objects: [],
          options: { readonly: false },
          page: 1,
          per: 25
        }, headers: { referer: edit_thing_path(@parent) }

        assert_response :success
      end

      def with_user_filter(scope, stored_filter, restriction: nil)
        previous_user_filters = DataCycleCore.user_filters
        DataCycleCore.user_filters = {
          tmp_reusable_embedded: {
            'segments' => [{ 'name' => 'DataCycleCore::Abilities::Segments::UsersByRole', 'parameters' => ['all'] }],
            'force' => true,
            'scope' => [scope],
            'object_browser_restriction' => restriction,
            'stored_filter' => stored_filter
          }.compact
        }

        yield
      ensure
        DataCycleCore.user_filters = previous_user_filters
      end

      test 'object browser offers only flagged embedded of the allowed templates' do
        browse_embedded

        assert_includes @response.body, 'flagged block'
        assert_not_includes @response.body, 'unflagged block'
        assert_not_includes @response.body, 'other template block'
      end

      # what the edited attribute holds arrives as `excluded` (EmbeddedObject writes the form's ids to
      # data-excluded), so a block removed in the form can be linked again before the save; what the
      # content embeds under its other attributes is read from the record
      test 'object browser leaves out what the form holds and what other attributes embed' do
        block = @parent.embedded_creative_work.detect { |e| e.name == 'flagged block' }
        browse_embedded(content_id: @parent.id, excluded: [block.id])

        assert_not_includes @response.body, 'flagged block'

        browse_embedded(content_id: @parent.id)

        assert_includes @response.body, 'flagged block'

        browse_embedded(content_id: @parent.id, key: 'another_embedded')

        assert_not_includes @response.body, 'flagged block'

        other = DataCycleCore::TestPreparations.create_content(template_name: 'Embedded-Entity-Reusable', data_hash: { 'name' => 'other parent' })
        browse_embedded(content_id: other.id)

        assert_includes @response.body, 'flagged block'
      end

      test 'object browser keeps the template restriction for embedded definitions' do
        browse_embedded(@parent.schema.dig('properties', 'embedded_creative_work').merge('template_name' => ['Embedded-Creative-Work-2']))

        assert_not_includes @response.body, 'flagged block'
      end

      test 'a user filter of the object browser leaves the flagged embedded offered' do
        with_user_filter('object_browser', [{ 'with_external_source' => true }]) { browse_embedded }

        assert_includes @response.body, 'flagged block'
      end

      test 'a user filter of the embedded object browser narrows the flagged embedded' do
        with_user_filter('object_browser_embedded', [{ 'with_external_source' => true }]) { browse_embedded }

        assert_not_includes @response.body, 'flagged block'
      end

      test 'a union user filter offers the flagged embedded that one of its branches admits' do
        with_user_filter('object_browser_embedded', [{ 'union' => [{ 'with_external_source' => true }, { 'template_names' => ['Embedded-Creative-Work-Reusable'] }] }]) do
          browse_embedded
        end

        assert_includes @response.body, 'flagged block'
      end

      test 'a user filter of the embedded object browser keeps to the attributes its restriction names' do
        with_user_filter('object_browser_embedded', [{ 'with_external_source' => true }], restriction: { 'Embedded-Entity-Reusable' => 'another_embedded' }) do
          browse_embedded(content_id: @parent.id)
        end

        assert_includes @response.body, 'flagged block'

        with_user_filter('object_browser_embedded', [{ 'with_external_source' => true }], restriction: { 'Embedded-Entity-Reusable' => 'embedded_creative_work' }) do
          browse_embedded(content_id: @parent.id)
        end

        assert_not_includes @response.body, 'flagged block'
      end

      test 'object browser offers no embedded while the feature is disabled' do
        DataCycleCore::Feature::ReusableEmbedded.stub(:enabled?, false) do
          browse_embedded
        end

        assert_not_includes @response.body, 'flagged block'
      end

      test 'a linked block is one record with two parents, shown with usage badge and copy button' do
        block = @parent.embedded_creative_work.detect { |e| e.name == 'flagged block' }
        second = DataCycleCore::TestPreparations.create_content(
          template_name: 'Embedded-Entity-Reusable',
          data_hash: { 'name' => 'second parent', 'embedded_creative_work' => [{ 'id' => block.id, 'template_name' => 'Embedded-Creative-Work-Reusable' }] }
        )

        assert_equal [@parent.id, second.id].sort, block.content_a.pluck(:id).sort

        get edit_thing_path(second)

        assert_response :success
        assert_select ".content-object-item[data-id='#{block.id}'] .reusable-embedded-badge", text: '2'
        assert_select ".content-object-item[data-id='#{block.id}'] .unlink-embedded", 1

        unflagged = @parent.embedded_creative_work.detect { |e| e.name == 'unflagged block' }
        get edit_thing_path(@parent)

        assert_select ".content-object-item[data-id='#{block.id}'] .reusable-embedded-badge", text: '2'
        assert_select ".content-object-item[data-id='#{unflagged.id}'] .reusable-embedded-badge", 0
        assert_select ".content-object-item[data-id='#{unflagged.id}'] .unlink-embedded", 0

        # the flag removed, the block stays shared: badge and unlink button stay
        block.set_data_hash(data_hash: { 'reusable' => false })
        get edit_thing_path(@parent)

        assert_select ".content-object-item[data-id='#{block.id}'] .reusable-embedded-badge", text: '2'
        assert_select ".content-object-item[data-id='#{block.id}'] .unlink-embedded", 1
      end

      # the link row is written by the save, the button to undo the link must not wait for it
      test 'a block linked into a form counts that form as a parent before the save' do
        block = @parent.embedded_creative_work.detect { |e| e.name == 'flagged block' }
        second = DataCycleCore::TestPreparations.create_content(template_name: 'Embedded-Entity-Reusable', data_hash: { 'name' => 'second parent' })

        post render_embedded_object_thing_path(second), xhr: true, as: :json, params: {
          content_id: second.id,
          content_type: second.class.table_name,
          definition: second.schema.dig('properties', 'embedded_creative_work'),
          key: 'thing[datahash][embedded_creative_work]',
          locale: 'de',
          index: 0,
          object_ids: [block.id],
          options: { readonly: false }
        }, headers: { referer: edit_thing_path(second) }

        assert_response :success
        html = Nokogiri::HTML.fragment(response.parsed_body['html'])

        assert_equal '2', html.css('.reusable-embedded-badge').first.text
        assert_equal 1, html.css('.unlink-embedded').size
        assert_equal [@parent.id], block.content_a.pluck(:id)
      end

      # The form inserts a linked block expanded and loads its fields, so the save sends the id
      # together with them -- not the bare reference the model tests link with.
      test 'saving a form that links a flagged block of another page links it with its fields' do
        block = @parent.embedded_creative_work.detect { |e| e.name == 'flagged block' }
        second = DataCycleCore::TestPreparations.create_content(template_name: 'Embedded-Entity-Reusable', data_hash: { 'name' => 'second parent' })

        patch thing_path(second), params: {
          thing: {
            datahash: {
              embedded_creative_work: [{
                datahash: { id: block.id, template_name: 'Embedded-Creative-Work-Reusable', reusable: 'true' },
                translations: { de: { name: 'flagged block renamed' } }
              }]
            }
          }
        }, headers: { referer: edit_thing_path(second) }

        assert_equal I18n.t('controllers.success.updated', data: second.template_name, locale: DataCycleCore.ui_locales.first), flash[:success]
        assert_equal [@parent.id, second.id].sort, block.content_a.pluck(:id).sort
        assert_equal 'flagged block renamed', block.reload.name
      end

      # a page with one block that embeds nested_count blocks, the last of them flagged
      def create_nested_parent(nested_count: 1)
        nested = Array.new(nested_count) { |i| { 'name' => "nested #{i + 1}", 'reusable' => i == nested_count - 1 } }

        DataCycleCore::TestPreparations.create_content(
          template_name: 'Embedded-Entity-Reusable',
          data_hash: {
            'name' => 'nested parent',
            'embedded_creative_work' => [{ 'template_name' => 'Embedded-Creative-Work-Reusable', 'name' => 'outer block', 'nested_creative_work' => nested }]
          }
        )
      end

      NESTED_KEY = 'thing[datahash][embedded_creative_work][0][datahash][nested_creative_work]'

      # the page is never the direct parent of a nested block, so it must not be counted as one to be
      test 'a nested flagged block counts its embedding block, not the page' do
        nested_parent = create_nested_parent
        outer = nested_parent.embedded_creative_work.first
        nested = outer.nested_creative_work.first

        # a saved block's properties are loaded the way the browser loads them
        get edit_thing_path(nested_parent)

        assert_response :success
        properties = css_select(".content-object-item[data-id='#{outer.id}'] .embedded-properties").first

        post remote_render_path, xhr: true, as: :json, params: {
          partial: properties['data-remote-path'],
          options: JSON.parse(properties['data-remote-options'])
        }, headers: { referer: edit_thing_path(nested_parent) }

        assert_response :success
        html = Nokogiri::HTML.fragment(response.body)

        assert_equal '1', html.css(".content-object-item[data-id='#{nested.id}'] .reusable-embedded-badge").first.text
        assert_empty html.css(".content-object-item[data-id='#{nested.id}'] .unlink-embedded")
        # the nested editor tells its items and its browser who their parent is
        assert_equal outer.id, html.css('.embedded-object').first['data-parent-id']
        assert_equal outer.id, html.css('.reusable-embedded-browser').first['data-content-id']
      end

      test 'a nested block rendered on request counts the parent the request names' do
        nested_parent = create_nested_parent
        outer = nested_parent.embedded_creative_work.first
        nested = outer.nested_creative_work.first

        post render_embedded_object_thing_path(nested_parent), xhr: true, as: :json, params: {
          content_id: nested_parent.id,
          parent_id: outer.id,
          definition: outer.schema.dig('properties', 'nested_creative_work'),
          key: NESTED_KEY,
          locale: 'de',
          index: 1,
          object_ids: [nested.id],
          options: { readonly: false }
        }, headers: { referer: edit_thing_path(nested_parent) }

        assert_response :success
        html = Nokogiri::HTML.fragment(response.parsed_body['html'])

        assert_equal '1', html.css('.reusable-embedded-badge').first.text
        assert_empty html.css('.unlink-embedded')
      end

      test 'a nested block loaded on the second page counts its embedding block' do
        nested_parent = create_nested_parent(nested_count: DataCycleCore.linked_objects_page_size + 1)
        outer = nested_parent.embedded_creative_work.first
        nested = outer.nested_creative_work.detect(&:reusable?)

        post load_more_linked_objects_thing_path(outer), xhr: true, as: :json, params: {
          content_id: nested_parent.id,
          key: 'nested_creative_work',
          complete_key: NESTED_KEY,
          definition: outer.schema.dig('properties', 'nested_creative_work'),
          load_more_action: 'embedded_object',
          locale: 'de',
          editable: true,
          options: { readonly: false }
        }, headers: { referer: edit_thing_path(nested_parent) }

        assert_response :success
        html = Nokogiri::HTML.fragment(response.parsed_body['html'])

        assert_equal '1', html.css(".content-object-item[data-id='#{nested.id}'] .reusable-embedded-badge").first.text
        assert_empty html.css(".content-object-item[data-id='#{nested.id}'] .unlink-embedded")
      end

      test 'a copy of a flagged block is rendered without the flag' do
        block = @parent.embedded_creative_work.detect { |e| e.name == 'flagged block' }

        post render_embedded_object_thing_path(@parent), xhr: true, as: :json, params: {
          content_id: @parent.id,
          content_type: @parent.class.table_name,
          definition: @parent.schema.dig('properties', 'embedded_creative_work'),
          key: 'thing[datahash][embedded_creative_work]',
          locale: 'de',
          index: 5,
          object_ids: [block.id],
          duplicated_content: true,
          options: { readonly: false }
        }, headers: { referer: edit_thing_path(@parent) }

        assert_response :success
        html = Nokogiri::HTML.fragment(response.parsed_body['html'])

        assert_equal 1, html.css('input[type="checkbox"][name$="[reusable]"]').size
        assert_empty html.css('input[type="checkbox"][name$="[reusable]"][checked]')
        assert_empty html.css('input[type="hidden"][name$="[id]"]')
        assert_predicate block.reload, :reusable?
      end

      # the same rule duplicate_data_hash applies to a page duplicate: a flagged block inside the
      # copied one is linked, everything else is copied
      test 'a copy keeps a nested flagged block as a link' do
        block = @parent.embedded_creative_work.detect { |e| e.name == 'flagged block' }
        hashes = @parent.embedded_creative_work.map do |e|
          hash = { 'id' => e.id, 'template_name' => e.template_name }
          e.id == block.id ? hash.merge('nested_creative_work' => [{ 'name' => 'nested flagged', 'reusable' => true }, { 'name' => 'nested plain' }]) : hash
        end
        @parent.set_data_hash(data_hash: { 'embedded_creative_work' => hashes })
        nested_flagged, nested_plain = block.reload.nested_creative_work.to_a

        post render_embedded_object_thing_path(@parent), xhr: true, as: :json, params: {
          content_id: @parent.id,
          content_type: @parent.class.table_name,
          definition: @parent.schema.dig('properties', 'embedded_creative_work'),
          key: 'thing[datahash][embedded_creative_work]',
          locale: 'de',
          index: 7,
          object_ids: [block.id],
          duplicated_content: true,
          options: { readonly: false }
        }, headers: { referer: edit_thing_path(@parent) }

        assert_response :success
        ids = Nokogiri::HTML.fragment(response.parsed_body['html']).css('input[type="hidden"][name$="[id]"]').pluck('value')

        assert_equal [nested_flagged.id], ids
        assert_not_includes ids, nested_plain.id
      end

      # the same for a copy rendered from the form, which sends the ids of the nested items along
      test 'a copy from form data keeps a nested flagged block as a link' do
        block = @parent.embedded_creative_work.detect { |e| e.name == 'flagged block' }
        hashes = @parent.embedded_creative_work.map do |e|
          hash = { 'id' => e.id, 'template_name' => e.template_name }
          e.id == block.id ? hash.merge('nested_creative_work' => [{ 'name' => 'nested flagged', 'reusable' => true }, { 'name' => 'nested plain' }]) : hash
        end
        @parent.set_data_hash(data_hash: { 'embedded_creative_work' => hashes })
        nested_flagged, nested_plain = block.reload.nested_creative_work.to_a

        post render_embedded_object_thing_path(@parent), xhr: true, as: :json, params: {
          content_id: @parent.id,
          content_type: @parent.class.table_name,
          definition: @parent.schema.dig('properties', 'embedded_creative_work'),
          key: 'thing[datahash][embedded_creative_work]',
          locale: 'de',
          index: 7,
          duplicated_content: true,
          embedded_template: 'Embedded-Creative-Work-Reusable',
          copy_data: {
            'datahash' => {
              'id' => block.id,
              'template_name' => 'Embedded-Creative-Work-Reusable',
              'nested_creative_work' => [
                { 'datahash' => { 'id' => nested_flagged.id, 'template_name' => 'Embedded-Creative-Work-2', 'reusable' => 'true' } },
                { 'datahash' => { 'id' => nested_plain.id, 'template_name' => 'Embedded-Creative-Work-2' } }
              ]
            },
            'translations' => { 'de' => { 'name' => 'flagged block' } }
          },
          options: { readonly: false }
        }, headers: { referer: edit_thing_path(@parent) }

        assert_response :success
        ids = Nokogiri::HTML.fragment(response.parsed_body['html']).css('input[type="hidden"][name$="[id]"]').pluck('value')

        assert_equal [nested_flagged.id], ids
      end

      test 'edit form offers linking in the plus dropdown while the feature is enabled' do
        get edit_thing_path(@parent)

        assert_response :success
        assert_select '.new-embedded-object-links .select-existing-embedded', 1
        assert_select '.new-embedded-object-links .divider', 1
        assert_select '.reusable-embedded-browser[data-definition*="Embedded-Creative-Work-Reusable"]', 1

        plain = DataCycleCore::TestPreparations.create_content(template_name: 'Embedded-Entity-Creative-Work-1', data_hash: { 'name' => 'plain' })
        get edit_thing_path(plain)

        assert_response :success
        assert_select '.new-embedded-object-links .select-existing-embedded', 1

        DataCycleCore::Feature::ReusableEmbedded.stub(:enabled?, false) do
          get edit_thing_path(plain)
        end

        assert_select '.select-existing-embedded', 0
        assert_select '.new-embedded-object-links', 0
      end
    end
  end
end
