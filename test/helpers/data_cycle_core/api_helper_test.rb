# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ApiHelperTest < ActionView::TestCase
    include DataCycleCore::ApiHelper

    ContentDouble = Struct.new(:embedded, :translatable, :locale) do
      def embedded? = embedded
      def translatable? = translatable
      def first_available_locale = locale
    end

    # equal to any other, so only ids tell items apart
    ItemDouble = Struct.new(:id) do
      def ==(_other) = true
    end

    # Thing.new insists on a template; the cache key only reads id/updated_at/cache_valid_since, so
    # instantiate builds the row those three come from without touching the database.
    def thing_double(id)
      DataCycleCore::Thing.instantiate({ 'id' => id, 'updated_at' => nil, 'cache_valid_since' => nil })
    end

    test 'attribute_key camelizes the key when no api name is configured' do
      assert_equal 'myAttributeName', attribute_key('my_attribute_name', {})
    end

    test 'api_definition merges the versioned config and strips other versions' do
      @api_context = 'api'
      @api_version = 4

      assert_equal({ 'name' => 'x', 'disabled' => true }, api_definition({ 'api' => { 'name' => 'x', 'v4' => { 'disabled' => true } } }))
    end

    test 'api_definition returns an empty hash when the context is missing' do
      assert_equal({}, api_definition({ 'other' => {} }, 4, 'api'))
    end

    test 'attribute_disabled? reads the disabled flag from the api definition' do
      assert attribute_disabled?({ 'api' => { 'disabled' => true } }, 4, 'api')
      assert_not attribute_disabled?({ 'api' => {} }, 4, 'api')
    end

    test 'included_attribute? handles defaults, wildcards and explicit lists' do
      assert included_attribute?('@id', nil)
      assert_not included_attribute?('name', nil)
      assert included_attribute?('name', [['full', 'recursive']])
      assert included_attribute?('name', [['name'], ['other']], false)
      assert_not included_attribute?('missing', [['name']], false)
    end

    test 'fields_attribute? treats a wildcard as matching everything' do
      assert fields_attribute?('anything', [['*']])
      assert fields_attribute?('name', [['name']], false)
      assert_not fields_attribute?('missing', [['name']], false)
    end

    test 'included_attribute_not_full? excludes full recursive lists' do
      assert included_attribute_not_full?('name', [['name']])
      assert_not included_attribute_not_full?('name', [['full', 'recursive']])
    end

    test 'attribute_visible? combines include and fields lists' do
      assert attribute_visible?('@id', {})
      assert attribute_visible?('name', { include: [['name']] })
      assert attribute_visible?('whatever', { fields: [['*']] })
      assert_not attribute_visible?('missing', { include: [['name']], fields: [['other']] })
    end

    test 'subtree_for drops the matched prefix or returns the full list' do
      assert_equal [['b'], ['c']], subtree_for('a', [['a', 'b'], ['a', 'c'], ['x']])
      assert_equal [['full', 'recursive']], subtree_for('a', [['full', 'recursive']])
    end

    test 'attribute_wildcard? detects the star entry' do
      assert attribute_wildcard?([['*']])
      assert_not attribute_wildcard?([['name']])
      assert_nil attribute_wildcard?(nil)
    end

    test 'full_recursive? requires both full and recursive in the first entry' do
      assert full_recursive?([['full', 'recursive']])
      assert_not full_recursive?([['name']])
    end

    test 'inherit_options copies ancestor ids and languages' do
      result = inherit_options(nil, { ancestor_ids: [1], languages: ['de'] })

      assert_equal [1], result[:ancestor_ids]
      assert_equal ['de'], result[:languages]
    end

    test 'select_attributes returns the first element of each entry' do
      assert_equal ['a', 'c'], select_attributes([['a', 'b'], ['c']])
      assert_equal [], select_attributes(nil)
    end

    test 'serialize_language joins the languages with a comma' do
      assert_equal 'de,en', serialize_language(['de', 'en'])
    end

    test 'in_language? is true for translatable content or matching language' do
      assert in_language?(ContentDouble.new(false, true, :de), { languages: [] })
      assert in_language?(ContentDouble.new(false, false, :de), { languages: ['de'] })
      assert in_language?(ContentDouble.new(true, false, :en), { translatable_embedded: true, languages: [] })
      assert_not in_language?(ContentDouble.new(false, false, :de), { languages: ['en'] })
    end

    test 'api_value_format wraps the value with the configured prepend and append' do
      assert_equal 'x', api_value_format('x', nil)
      assert_equal 'x', api_value_format('x', {})
      assert_equal '<x>', api_value_format('x', { 'format' => { 'prepend' => '<', 'append' => '>' } })
      assert_equal '', api_value_format('', { 'format' => { 'prepend' => '<' } })
    end

    test 'merge_keeping_order keeps the order of a third locale that lists items two others added' do
      intro, image_de, image_en, text = ['intro', 'image de', 'image en', 'text'].map { |id| ItemDouble.new(id) }

      merged = merge_keeping_order([[intro, image_de, text], [intro, image_en, text], [intro, image_en, image_de, text]])

      assert_equal ['intro', 'image en', 'image de', 'text'], merged.map(&:id)
    end

    test 'merge_keeping_order takes the earlier locale first and keeps separate copies apart' do
      intro, image_de, image_en, text = ['intro', 'image de', 'image en', 'text'].map { |id| ItemDouble.new(id) }
      de_a, de_b, en_a, en_b = ['de a', 'de b', 'en a', 'en b'].map { |id| ItemDouble.new(id) }

      assert_equal ['intro', 'image de', 'image en', 'text'], merge_keeping_order([[intro, image_de, text], [intro, image_en, text]]).map(&:id)
      assert_equal ['de a', 'de b', 'en a', 'en b'], merge_keeping_order([[de_a, de_b], [en_a, en_b]]).map(&:id)
      assert_equal ['de a', 'de b'], merge_keeping_order([[de_a, de_b], [de_b, de_a]]).map(&:id)
    end

    test 'merge_overlay merges overlay values and skips blanks' do
      assert_equal({ 'a' => '1' }, merge_overlay({}, { 'a' => '1', 'b' => nil }))
      assert_equal({ 'dc:classification' => ['x', 'y'] }, merge_overlay({ 'dc:classification' => ['x'] }, { 'dc:classification' => ['y'] }))
      assert_equal({}, merge_overlay({}, { 'a' => nil }))
    end

    test 'geoshape_as_json wraps polygons and lines and ignores other geometries' do
      factory = RGeo::Geographic.spherical_factory(srid: 4326)
      line = factory.line_string([factory.point(0, 0), factory.point(1, 1)])

      assert_nil geoshape_as_json(nil)
      assert_nil geoshape_as_json(factory.point(0, 0))
      assert_equal ['line'], geoshape_as_json(line).keys
    end

    test 'build_new_options_object returns the options unchanged for the graph attribute' do
      options = { fields: [], include: [], ancestor_ids: [], languages: [] }

      assert_equal options, build_new_options_object('@graph', options)
    end

    test 'build_new_options_object descends into a field-filtered subtree' do
      options = { fields: [['name', 'sub']], include: [], field_filter: true, ancestor_ids: [], languages: [] }
      result = build_new_options_object('name', options)

      assert_equal [['sub']], result[:fields]
      assert result[:field_filter]
    end

    test 'build_new_options_object falls back to the default attributes when not included' do
      options = { fields: [['name']], include: [['name']], field_filter: false, ancestor_ids: [], languages: [] }
      result = build_new_options_object('missing', options)

      assert_equal [['@id'], ['@type']], result[:fields]
      assert result[:field_filter]
    end

    test 'render_slugified_name slugifies a single language and is nil without languages' do
      assert_nil render_slugified_name(struct_double(name: 'Hello World'), [])
      assert_equal 'hello-world', render_slugified_name(struct_double(name: 'Hello World'), ['de'])
    end

    test 'render_slugified_name returns a localized array for multiple languages' do
      result = render_slugified_name(struct_double(name: 'Hello'), ['de', 'en'])

      assert_equal 2, result.size
      assert_equal({ '@language' => 'de', '@value' => 'hello' }, result.first)
    end

    test 'ordered_api_properties orders by sorting and skips internal properties' do
      validation = {
        'properties' => {
          'b' => { 'type' => 'string', 'sorting' => 2 },
          'a' => { 'type' => 'string', 'sorting' => 1 },
          'id' => { 'type' => 'string', 'sorting' => 0 }
        }
      }

      assert_equal ['a', 'b'], ordered_api_properties(validation:).map(&:first)
      assert_nil ordered_api_properties(validation: nil)
    end

    # Pinned: every render addresses the entries it wrote before #50623, so neither digest may move or
    # the live API and the DZT push start cold. @expand_language decides which of the two is being
    # pinned - ApiBaseController sets it to false on every v4 request, while the export renders through
    # LocalizationService.view_helpers, which leaves it nil.
    test 'api_v4_cache_key keeps the key the live API addresses' do
      thing = thing_double('05a95ba0-b4b1-4c33-9c9e-0f4e2c9f1a03')
      @expand_language = false

      assert_equal "data_cycle_core/thing/#{thing.id}_de__#{thing.updated_at&.iso8601(3)}__0913d3d37cc77bd080d355cf8724ab62",
                   api_v4_cache_key(thing, ['de'], [['image']], [])
      assert_equal "data_cycle_core/thing/#{thing.id}_de__#{thing.updated_at&.iso8601(3)}__87139143bad45a5dc6c82b32e87cd5b8",
                   api_v4_cache_key(thing, ['de'], [['full', 'recursive']], [])
    end

    test 'api_v4_cache_key keeps the key the export addresses' do
      thing = thing_double('05a95ba0-b4b1-4c33-9c9e-0f4e2c9f1a03')

      assert_equal "data_cycle_core/thing/#{thing.id}_de__#{thing.updated_at&.iso8601(3)}__1c1b2d502a408a528eafd79009812451",
                   api_v4_cache_key(thing, ['de'], [['image']], [])
      assert_equal "data_cycle_core/thing/#{thing.id}_de__#{thing.updated_at&.iso8601(3)}__51344a6ca055c2fa2817b05aa70bc0f2",
                   api_v4_cache_key(thing, ['de'], [['full', 'recursive']], [])
    end

    # Pinned as the keys read before #53792 dropped the API subversion argument: the slot it filled
    # stays empty, and the linked stored filter and concept schemes still reach the digest.
    test 'api_v4_cache_key keeps the key of a thing with a linked stored filter and concept schemes' do
      @expand_language = false
      thing = DataCycleCore::Thing.instantiate({
        'id' => '05a95ba0-b4b1-4c33-9c9e-0f4e2c9f1a03',
        'updated_at' => Time.zone.parse('2026-01-02T04:04:05.678+01:00'),
        'cache_valid_since' => Time.zone.parse('2026-02-03T05:05:06.789+01:00')
      })
      linked_stored_filter = Struct.new(:linked_contents_cache_key).new('lsf-key')

      assert_equal 'data_cycle_core/thing/05a95ba0-b4b1-4c33-9c9e-0f4e2c9f1a03_de,en__2026-01-02T04:04:05.678+01:00_2026-02-03T05:05:06.789+01:00_bbc69513174f0554c9f44eb0e7fab4fa',
                   api_v4_cache_key(thing, ['en', 'de'], [['image']], [['name']], linked_stored_filter, ['tree-b', 'tree-a'])
    end

    test 'api_v4_cache_key keeps the key of a concept' do
      @expand_language = false
      concept = DataCycleCore::Concept.instantiate({
        'id' => '2b0c9a5e-7d4f-4b8e-9a61-3c2f0e6d1b74',
        'updated_at' => Time.zone.parse('2026-01-02T04:04:05.678+01:00')
      })

      assert_equal 'data_cycle_core/concept/2b0c9a5e-7d4f-4b8e-9a61-3c2f0e6d1b74_de__2026-01-02T04:04:05.678+01:00_300274d19827d1cdc9c6b9f1a1a12a90',
                   api_v4_cache_key(concept, ['de'], [['skos:broader']], [])
    end
  end
end
