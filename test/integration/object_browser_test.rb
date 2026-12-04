# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ObjectBrowserTest < ActionDispatch::IntegrationTest
    include Devise::Test::IntegrationHelpers
    include Engine.routes.url_helpers

    setup do
      @routes = Engine.routes
      @biografy = DataCycleCore::TestPreparations.create_content(template_name: 'Biografie', data_hash: { name: 'TestBiografie' })
      @person = DataCycleCore::TestPreparations.create_content(template_name: 'Person', data_hash: { given_name: 'Der', family_name: 'Tester' })
      sign_in(User.find_by(email: 'tester@datacycle.at'))
    end

    test 'get all persons in object_browser' do
      post object_browser_show_path, xhr: true, as: :json, params: {
        append: false,
        definition: @biografy.schema.dig('properties', 'about'),
        editable: true,
        excluded: [],
        key: 'thing[datahash][about]',
        locale: 'de',
        objects: [],
        options: {
          readonly: false
        },
        page: 1,
        per: 25,
        type: @biografy.schema_type,
        template_name: @biografy.template_name,
        search: @person.family_name
      }, headers: {
        referer: thing_path(@biografy)
      }

      assert_response :success
      assert_includes @response.body, @person.title
    end

    test 'copy persons in split view' do
      post object_browser_find_path, xhr: true, as: :json, params: {
        class: @person.class.name,
        template_name: @person.template_name,
        definition: @biografy.schema.dig('properties', 'about'),
        editable: true,
        external: false,
        key: 'thing[datahash][about]',
        ids: [
          @person.id
        ],
        locale: 'de',
        objects: [],
        options: {
          readonly: false
        },
        type: @person.schema_type
      }, headers: {
        referer: edit_thing_path(@biografy)
      }

      assert_response :success
      assert_includes @response.body, @person.title
    end

    test 'copy persons in split view with external id' do
      external_key = 'xxx-xxx-xxx'
      # #33550: an external_key is only an identity together with its external system (it lives in the
      # primary external_system_syncs row now), so the person needs an external source to be found by key.
      @person.update(external_key:, external_source_id: DataCycleCore::ExternalSystem.find_by(identifier: 'local-system').id)

      post object_browser_find_path, xhr: true, as: :json, params: {
        class: @person.class.name,
        template_name: @person.template_name,
        definition: @biografy.schema.dig('properties', 'about'),
        editable: true,
        external: true,
        key: 'thing[datahash][about]',
        ids: [
          external_key
        ],
        locale: 'de',
        objects: [],
        options: {
          readonly: false
        },
        type: @person.schema_type
      }, headers: {
        referer: edit_thing_path(@biografy)
      }

      assert_response :success
      assert_includes @response.body, @person.title
    end

    test 'show person details in object browser' do
      post object_browser_details_path, xhr: true, as: :json, params: {
        class: @person.class.name,
        definition: @biografy.schema.dig('properties', 'about'),
        key: 'thing[datahash][about]',
        id: @person.id,
        locale: 'de',
        options: {
          readonly: false
        },
        type: @person.schema_type
      }, headers: {
        referer: edit_thing_path(@biografy)
      }

      assert_response :success
      assert_includes @response.body, @person.title
    end

    test 'object browser lists a product whose template has no manufacturer' do
      product = DataCycleCore::TestPreparations.create_content(template_name: 'Produkt', data_hash: { name: 'OB product without manufacturer' })

      without_product_manufacturer do
        post object_browser_show_path, xhr: true, as: :json, params: {
          definition: { type: 'linked', template_name: 'Produkt' },
          key: 'thing[datahash][about]',
          locale: 'de',
          page: 1,
          per: 25
        }, headers: {
          referer: thing_path(@biografy)
        }
      end

      assert_response :success
      assert_includes @response.body, product.title
    end

    test 'show details of a product whose template has no manufacturer' do
      product = DataCycleCore::TestPreparations.create_content(template_name: 'Produkt', data_hash: { name: 'OB product details without manufacturer' })

      without_product_manufacturer do
        post object_browser_details_path, xhr: true, as: :json, params: {
          class: product.class.name,
          definition: { type: 'linked', template_name: 'Produkt' },
          key: 'thing[datahash][about]',
          id: product.id,
          locale: 'de',
          type: product.schema_type
        }, headers: {
          referer: thing_path(@biografy)
        }
      end

      assert_response :success
      assert_includes @response.body, product.title
    end

    test 'limited_by_linked only offers contents linked to the current content' do
      factory = RGeo::Geographic.spherical_factory(srid: 4326)
      linked_poi = DataCycleCore::TestPreparations.create_content(template_name: 'POI', data_hash: { name: 'OB limited linked POI', location: factory.point(11.0, 47.0) })
      other_poi = DataCycleCore::TestPreparations.create_content(template_name: 'POI', data_hash: { name: 'OB limited unlinked POI', location: factory.point(11.1, 47.1) })
      linking = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'OB limited linking article', content_location: [linked_poi.id] })

      post object_browser_show_path, xhr: true, as: :json, params: {
        content_id: linking.id,
        definition: {
          type: 'linked',
          template_name: 'POI',
          ui: { edit: { options: { limited_by_linked: 'content_location' } } }
        },
        key: 'thing[datahash][content_location]',
        locale: 'de',
        page: 1,
        per: 25
      }, headers: {
        referer: edit_thing_path(linking)
      }

      assert_response :success
      assert_includes @response.body, linked_poi.title
      assert_not_includes @response.body, other_poi.title
    end

    test 'limited_by_linked restricts the result count to the linked set' do
      factory = RGeo::Geographic.spherical_factory(srid: 4326)
      poi_a = DataCycleCore::TestPreparations.create_content(template_name: 'POI', data_hash: { name: 'OB count POI a', location: factory.point(11.0, 47.0) })
      poi_b = DataCycleCore::TestPreparations.create_content(template_name: 'POI', data_hash: { name: 'OB count POI b', location: factory.point(11.1, 47.1) })
      DataCycleCore::TestPreparations.create_content(template_name: 'POI', data_hash: { name: 'OB count POI c unlinked', location: factory.point(11.2, 47.2) })
      linking = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'OB count linking article', content_location: [poi_a.id, poi_b.id] })

      post object_browser_show_path, xhr: true, as: :json, params: {
        content_id: linking.id,
        count_only: true,
        definition: {
          type: 'linked',
          template_name: 'POI',
          ui: { edit: { options: { limited_by_linked: 'content_location' } } }
        },
        key: 'thing[datahash][content_location]',
        locale: 'de'
      }, headers: {
        referer: edit_thing_path(linking)
      }

      assert_response :success
      assert_equal 2, response.parsed_body['count']
    end

    test 'limited_by_linked ignores non-linked-property relation names and does not invoke them' do
      factory = RGeo::Geographic.spherical_factory(srid: 4326)
      DataCycleCore::TestPreparations.create_content(template_name: 'POI', data_hash: { name: 'OB unsafe POI', location: factory.point(11.0, 47.0) })
      linking = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'OB unsafe linking article' })

      # `destroy` is a public zero-arg method on the content but not a linked
      # property, so it must be filtered out and never called.
      post object_browser_show_path, xhr: true, as: :json, params: {
        content_id: linking.id,
        count_only: true,
        definition: {
          type: 'linked',
          template_name: 'POI',
          ui: { edit: { options: { limited_by_linked: 'destroy' } } }
        },
        key: 'thing[datahash][content_location]',
        locale: 'de'
      }, headers: {
        referer: edit_thing_path(linking)
      }

      assert_response :success
      assert_equal 0, response.parsed_body['count']
      assert DataCycleCore::Thing.exists?(linking.id), 'content must not be destroyed by a forged limited_by_linked relation'
    end

    test 'object browser handles a definition with an empty ui hash' do
      factory = RGeo::Geographic.spherical_factory(srid: 4326)
      poi = DataCycleCore::TestPreparations.create_content(template_name: 'POI', data_hash: { name: 'OB empty ui POI', location: factory.point(11.0, 47.0) })

      # The frontend posts the property definition as JSON, so an empty `ui: {}`
      # (a property without ui config) arrives as an empty hash. It must survive
      # `NormalizeService.normalize_parameters` as a hash - if it is turned into
      # `[]`, the `dig('ui', ...)` reads in the query and the grid rendering raise
      # `TypeError: no implicit conversion of Symbol into Integer`.
      post object_browser_show_path, xhr: true, as: :json, params: {
        definition: {
          type: 'linked',
          template_name: 'POI',
          ui: {}
        },
        key: 'thing[datahash][content_location]',
        locale: 'de',
        page: 1,
        per: 25
      }, headers: {
        referer: edit_thing_path(poi)
      }

      assert_response :success
      assert_includes @response.body, poi.title
    end

    # #47880: request filters reach the query after the user filters, so a similarity named there
    # would compare against a content the viewer may not see. Without the guard, the browser listed
    # only the hidden POI's neighbour within 0.1 and ordered by the distance to it.
    test 'the object browser ignores a similarity filter from the request' do
      with_similarity_pois do |source, near, far|
        browse_pois([near, far], f: { 'similarity' => { 'c' => 'a', 't' => 'similar_to', 'v' => similar_to(source, 'max_distance' => 0.1) } })

        assert_response :success
        assert_includes @response.body, near.title
        assert_includes @response.body, far.title
      end
    end

    test 'the object browser ignores a semantic sort from the request' do
      with_similarity_pois do |source, near, far|
        browse_pois([near, far], s: { v: [{ 'm' => 'similarity_semantic', 'o' => 'ASC', 'v' => similar_to(source) }] })

        assert_response :success
        assert_operator @response.body.index(far.title), :<, @response.body.index(near.title)
      end
    end

    test 'the map editor ignores a similarity filter from the request' do
      with_similarity_pois do |source, near, far|
        post geojson_for_map_editor_things_path, params: { template_name: 'POI', ids: [near.id, far.id], filter: [{ 'c' => 'a', 't' => 'similar_to', 'v' => similar_to(source, 'max_distance' => 0.1) }] }

        assert_response :success
        assert_includes response.body, near.id
        assert_includes response.body, far.id
      end
    end

    test 'a guest whose link only lets them read may not open the object browser' do
      sign_in_guest_with_link('read')
      find_person

      assert_response :unauthorized
    end

    test 'a guest may open the object browser while a link lets them edit' do
      sign_in_guest_with_link('write')
      find_person

      assert_response :success
      assert_includes @response.body, @person.title
    end

    test 'an object_browser user filter restricted to an embedded attribute applies to that embedded' do
      with_tag_restricted_object_browser do
        browse_persons_for_embedded(parent_id: @poi.additional_information.first.id)

        assert_response :success
        assert_includes @response.body, @tagged_person.title
        assert_not_includes @response.body, @person.title
      end
    end

    test 'the restriction also applies to an embedded not saved yet, known by its template name only' do
      with_tag_restricted_object_browser do
        browse_persons_for_embedded(parent_template_name: 'Ergänzende Information')

        assert_response :success
        assert_includes @response.body, @tagged_person.title
        assert_not_includes @response.body, @person.title
      end
    end

    test 'a restriction keyed by the carrying content still covers the attribute of its embedded' do
      with_tag_restricted_object_browser('Event' => ['image']) do
        event = DataCycleCore::TestPreparations.create_content(template_name: 'Event', data_hash: { name: 'OB restricted event', sub_event: [{ name: 'OB restricted sub event' }] })

        post object_browser_show_path, xhr: true, as: :json, params: {
          content_id: event.id,
          parent_id: event.sub_event.first.id,
          definition: { type: 'linked', template_name: 'Person' },
          key: 'thing[datahash][sub_event][0][datahash][image]',
          locale: 'de',
          page: 1,
          per: 25
        }, headers: {
          referer: edit_thing_path(event)
        }

        assert_response :success
        assert_includes @response.body, @tagged_person.title
        assert_not_includes @response.body, @person.title
      end
    end

    test 'a copied embedded, whose row was rolled back after rendering, falls back to its template name' do
      with_tag_restricted_object_browser do
        browse_persons_for_embedded(parent_id: SecureRandom.uuid, parent_template_name: 'Ergänzende Information')

        assert_response :success
        assert_includes @response.body, @tagged_person.title
        assert_not_includes @response.body, @person.title
      end
    end

    test 'the overlay offers a concept select for each tree the attribute configures' do
      definition = @biografy.schema.dig('properties', 'about').deep_merge('ui' => { 'edit' => { 'options' => { 'filter' => [{ 'advanced' => { 'concept_ids' => ['Tags'] } }] } } })

      get remote_render_path, params: {
        partial: 'data_cycle_core/object_browser/editor_overlay',
        options: { html_id: 'about', content: { class: 'DataCycleCore::Thing', id: @biografy.id }, key: 'thing[datahash][about]', definition: }
      }

      assert_response :success
      assert_includes response.body, 'concept-filter'
      assert_includes response.body, 'data-tree-label="Tags"'
      assert_includes response.body, 'Nested Tag 1', 'a small tree lists its concepts instead of asking for a search term'
    end

    test 'a concept_ids request filter narrows the results to the chosen concepts' do
      create_tagged_person

      post object_browser_show_path, xhr: true, as: :json, params: {
        definition: @biografy.schema.dig('properties', 'about'),
        key: 'thing[datahash][about]',
        locale: 'de',
        page: 1,
        per: 25,
        filter: { f: { tags: { t: 'concept_ids', n: 'Tags', m: 'i', v: [@tag.id] } } }
      }, headers: {
        referer: thing_path(@biografy)
      }

      assert_response :success
      assert_includes @response.body, @tagged_person.title
      assert_not_includes @response.body, @person.title
    end

    private

    # Every Product template of this suite defines manufacturer, a project's need not.
    def without_product_manufacturer(&)
      cached_by_template_name = DataCycleCore::ThingTemplate.method(:cached_by_template_name)
      product_template = DataCycleCore::ThingTemplate.find_by(template_name: 'Produkt')
      product_template.schema['properties'].delete('manufacturer')

      DataCycleCore::ThingTemplate.stub(:cached_by_template_name, ->(name) { name == product_template.template_name ? product_template : cached_by_template_name.call(name) }, &)
    end

    def create_tagged_person
      @tag = DataCycleCore::Concept.for_tree('Tags').with_internal_name('Tag 1').first
      @tagged_person = DataCycleCore::TestPreparations.create_content(template_name: 'Person', data_hash: { given_name: 'Getaggter', family_name: 'Tester', tags: [@tag.id] })
    end

    def with_tag_restricted_object_browser(restriction = { 'Ergänzende Information' => ['image'] })
      previous_user_filters = DataCycleCore.user_filters
      create_tagged_person
      @poi = DataCycleCore::TestPreparations.create_content(template_name: 'POI', data_hash: { name: 'OB restricted POI', additional_information: [{ name: 'OB restricted embedded' }] })
      DataCycleCore.user_filters = {
        tagged_only: {
          'scope' => ['object_browser'],
          'force' => true,
          'segments' => [{ 'name' => 'DataCycleCore::Abilities::Segments::UsersByRole', 'parameters' => ['all'] }],
          'object_browser_restriction' => restriction,
          'stored_filter' => [{ 'with_classification_aliases_and_treename' => { 'treeLabel' => 'Tags', 'aliases' => ['Tag 1'] } }]
        }
      }

      yield
    ensure
      DataCycleCore.user_filters = previous_user_filters
    end

    def browse_persons_for_embedded(**parent)
      post object_browser_show_path, xhr: true, as: :json, params: {
        content_id: @poi.id,
        definition: { type: 'linked', template_name: 'Person' },
        key: 'thing[datahash][additional_information][0][datahash][image]',
        locale: 'de',
        page: 1,
        per: 25,
        **parent
      }, headers: {
        referer: edit_thing_path(@poi)
      }
    end

    def sign_in_guest_with_link(permissions)
      guest = User.create!(email: "object-browser-guest-#{SecureRandom.hex(4)}@example.com", given_name: 'Object Browser', family_name: 'Guest', password: Devise.friendly_token, confirmed_at: 1.day.ago, role: Role.find_by(name: 'guest'))
      DataLink.create!(item: @biografy, creator: User.find_by(email: 'tester@datacycle.at'), receiver: guest, permissions:)

      sign_in(guest)
    end

    # Three POIs with vectors in a space of their own: the source, hidden from the viewer by a user
    # filter of the object browser's scope, one at a distance of 0.07 to it and one at 0.22. The
    # farther one is created last, so it leads where nothing orders by distance.
    #
    # @yieldparam source [DataCycleCore::Thing]
    # @yieldparam near [DataCycleCore::Thing]
    # @yieldparam far [DataCycleCore::Thing]
    def with_similarity_pois
      space = ExternalSystem.find_or_create_by!(name: 'ObjectBrowser-Similarity-Space') { |system| system.identifier = 'object-browser-similarity-space' }
      source, near, far = { 'Source' => [1.0, 0.0, 0.0], 'Near' => [1.0, 0.4, 0.0], 'Far' => [1.0, 0.8, 0.0] }.map do |label, vector|
        poi = DataCycleCore::TestPreparations.create_content(template_name: 'POI', data_hash: { name: "OB Similarity #{label} #{SecureRandom.hex(4)}", location: RGeo::Geographic.spherical_factory(srid: 4326).point(11.0, 47.0) })
        Embedding.create!(thing: poi, external_system: space, embedding: vector, dimensions: vector.size)
        poi
      end
      @space = space
      previous_user_filters = DataCycleCore.user_filters.deep_dup
      DataCycleCore.user_filters = {
        tmp_object_browser_similarity: {
          'segments' => [{ 'name' => 'DataCycleCore::Abilities::Segments::UsersByRole', 'parameters' => [User.find_by(email: 'tester@datacycle.at').role.name] }],
          'force' => true,
          'scope' => ['object_browser'],
          'stored_filter' => [{ 't' => 'not_content_ids', 'v' => [source.id] }]
        }
      }

      yield source, near, far
    ensure
      DataCycleCore.user_filters = previous_user_filters if previous_user_filters
    end

    def similar_to(source, bounds = {})
      { 'thing' => source.id, 'external_system' => @space.id }.merge(bounds)
    end

    # The object browser of a linked POI attribute, narrowed to +pois+, with +filter+ as the request
    # names it.
    def browse_pois(pois, filter)
      post object_browser_show_path, xhr: true, as: :json, params: {
        definition: { type: 'linked', template_name: 'POI', ui: {} },
        key: 'thing[datahash][content_location]',
        locale: 'de',
        page: 1,
        per: 25,
        filter_ids: pois.map(&:id),
        filter:
      }
    end

    def find_person
      post object_browser_find_path, xhr: true, as: :json, params: {
        definition: @biografy.schema.dig('properties', 'about'),
        editable: true,
        key: 'thing[datahash][about]',
        ids: [@person.id],
        locale: 'de',
        options: { readonly: false }
      }
    end
  end
end
