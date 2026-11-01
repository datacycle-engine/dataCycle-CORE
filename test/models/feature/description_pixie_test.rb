# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Feature
    # #47878: who gets the descriptionPixie's wand, and what of a content its model reads. The
    # endpoint is under test in test/integration/feature/description_pixie_test.rb.
    class DescriptionPixieTest < DataCycleCore::TestCases::ActiveSupportTestCase
      PIXIE = DataCycleCore::Feature::DescriptionPixie

      # Answers the v4 render with +document+ as the content's node and records what it was asked.
      Renderer = Struct.new(:document) do
        def render(_format)
          { '@graph' => [document] }.to_json
        end
      end

      def with_rendered(document, configuration = {})
        calls = []
        PIXIE.stub(:configuration, ->(*) { configuration }) do
          DataCycleCore::ApiRenderer::ThingRendererV4.stub(:new, lambda { |**options|
            calls << options
            Renderer.new(document)
          }) { yield calls }
        end
      end

      def source_of(document)
        with_rendered(document) { JSON.parse(PIXIE.source_data(DataCycleCore::Thing.new(template_name: 'POI'), 'de') || 'null') }
      end

      def user_who(can_edit:, can_have_written:)
        user = DataCycleCore::User.new
        user.define_singleton_method(:can_attribute?) { |*| can_edit }
        user.define_singleton_method(:can?) { |action, *| action == :ai_lector && can_have_written }
        user
      end

      test 'it exposes its controller and routes modules' do
        assert_kind_of Module, PIXIE.controller_module
        assert_kind_of Module, PIXIE.routes_module
      end

      test 'it is allowed for any content while its backend feature is' do
        poi = DataCycleCore::Thing.new(template_name: 'POI')

        with_feature(PIXIE) do
          assert PIXIE.allowed?(poi)
          assert PIXIE.allowed?(DataCycleCore::Thing.new(template_name: 'Bild')), 'not an image pixie: what opts in is the attribute'
        end

        with_feature(PIXIE, dependencies_allowed: false) do
          assert_not PIXIE.allowed?(poi)
        end
      end

      test 'it offers an attribute that opted in to a user who may edit it and have the model write it' do
        poi = DataCycleCore::Thing.new(template_name: 'POI')

        with_feature(PIXIE, configuration: { 'attribute_keys' => ['description'] }) do
          assert PIXIE.offered?(poi, 'description', user_who(can_edit: true, can_have_written: true))
          assert_not PIXIE.offered?(poi, 'text', user_who(can_edit: true, can_have_written: true))
          assert_not PIXIE.offered?(poi, 'description', user_who(can_edit: false, can_have_written: true))
          # the aiLector's right, which projects grant to few roles (data.pixies verwenden)
          assert_not PIXIE.offered?(poi, 'description', user_who(can_edit: true, can_have_written: false))
          assert_not PIXIE.offered?(poi, 'description', nil)
        end
      end

      test 'the model reads the content itself, in its stored data' do
        content = DataCycleCore::TestPreparations.create_content(template_name: 'POI', data_hash: { name: 'Hochsteinalm', description: 'Hoch über dem Tal.' })

        PIXIE.stub(:configuration, ->(*) { {} }) do
          source = JSON.parse(PIXIE.source_data(content, 'de'))

          assert_equal 'Hochsteinalm', source['name']
          assert_equal 'Hoch über dem Tal.', source['description']
          # a content without the locale asked for is read in the one it has
          assert_equal 'Hochsteinalm', JSON.parse(PIXIE.source_data(content, 'en'))['name']
        end
      end

      test 'the document is rendered with the configured fields, includes and trees' do
        scheme = DataCycleCore::ConceptScheme.first
        configuration = { 'fields' => ['name'], 'include' => ['dc:classification'], 'classification_trees' => [scheme.name] }

        calls = with_rendered({ 'name' => 'Hochsteinalm', 'description' => 'Hoch über dem Tal.' }, configuration) do |rendered|
          PIXIE.source_data(DataCycleCore::Thing.new(template_name: 'POI'), 'de')
          rendered
        end

        assert_equal ['name'], calls.first[:fields_parameters]
        assert_equal ['dc:classification'], calls.first[:include_parameters]
        # without the trees dc:classification brings licences, sources and import keywords along
        assert_equal [scheme.id], calls.first[:classification_trees_parameters]
      end

      test "a template's :include: adds to the feature-wide one" do
        poi = with_own(DataCycleCore::Thing.new(template_name: 'POI'), nil, { 'include' => ['location'] })

        calls = with_rendered({ 'name' => 'Hochsteinalm', 'description' => 'Hoch über dem Tal.' }, { 'include' => ['dc:classification'] }) do |rendered|
          PIXIE.source_data(poi, 'de')
          rendered
        end

        # an event's place on top of what every text is written from
        assert_equal ['dc:classification', 'location'], calls.first[:include_parameters]
      end

      test 'a tree that does not exist keeps no concept, where none named keeps them all' do
        missing = with_rendered({ 'name' => 'Hochsteinalm' }, { 'classification_trees' => ['Gibt es nicht'] }) do |rendered|
          PIXIE.source_data(DataCycleCore::Thing.new(template_name: 'POI'), 'de')
          rendered
        end
        none = with_rendered({ 'name' => 'Hochsteinalm' }) do |rendered|
          PIXIE.source_data(DataCycleCore::Thing.new(template_name: 'POI'), 'de')
          rendered
        end

        # an import creates its trees on its first run; until then an empty filter would keep them all
        assert_equal [DataCycleCore::Feature::Concerns::AiLectorPixie::NO_TREE], missing.first[:classification_trees_parameters]
        assert_empty none.first[:classification_trees_parameters]
      end

      # shaped like the documents a local hub renders for a POI and an event
      DOCUMENT = {
        '@id' => 'ffffccba-8e8f-4ec9-99a4-c1e4edb9471d',
        '@type' => ['Place', 'TouristAttraction', 'dcls:POI'],
        'dc:multilingual' => true,
        'dc:translation' => ['de'],
        'dc:classification' => [{
          '@id' => '5d81408c-0f07-4ab3-b4a5-ad9c86f4c456',
          '@type' => 'skos:Concept',
          'dc:entityUrl' => 'https://dc.example.org/api/v4/concept_schemes/411d/concepts/5d81?language=de',
          'skos:prefLabel' => 'Hofladen',
          'skos:inScheme' => { '@id' => '411de6f0-0e89-40a8-bac1-42cd830e3a11', '@type' => 'skos:ConceptScheme' },
          'dct:created' => '2024-04-02T10:23:28.673+02:00',
          'dct:modified' => '2024-04-02T10:23:28.673+02:00'
        }],
        'name' => 'Tims Landbau',
        'description' => '<h2>Herzlich Willkommen bei Tim`s Landbau <br></h2><p>Hof &amp; Laden</p>',
        'startDate' => '2026-11-01T10:00:00.000+01:00',
        'eventAttendanceMode' => 'https://pending.schema.org/OfflineEventAttendanceMode',
        'isAccessibleForFree' => false,
        'image' => [{ '@id' => 'd0adad40-413b-485f-92a6-f257fcacfdda', '@type' => ['ImageObject', 'dcls:Bild'] }],
        'address' => {
          '@id' => 'ffffccba-8e8f-4ec9-99a4-49a975bdde82',
          '@type' => 'PostalAddress',
          'addressLocality' => 'Versmold',
          'name' => 'Tim Meier',
          'email' => 'hof@example.org',
          'telephone' => '+49 5423 1234',
          'faxNumber' => '+49 5423 1235'
        },
        'geo' => { '@type' => 'GeoCoordinates', 'longitude' => 8.18, 'latitude' => 52.06, 'elevation' => 1350.0 },
        'openingHoursSpecification' => [{
          '@id' => '67054b6c-c903-4b54-a027-8ea9f0ccf205',
          '@type' => 'OpeningHoursSpecification',
          'opens' => '09:00',
          'closes' => '18:00',
          'dayOfWeek' => ['https://schema.org/Monday', 'https://schema.org/PublicHolidays']
        }],
        # an included content, with the head every rendered content carries
        'location' => {
          '@id' => '9c1f0e33-5b7a-4e0e-8d0a-3c2f7c1d2b44',
          '@type' => ['Place', 'dcls:POI'],
          'dct:modified' => '2026-10-01T08:00:00.000+02:00',
          'dct:created' => '2025-01-01T08:00:00.000+01:00',
          'dc:touched' => '2026-10-02T08:00:00.000+02:00',
          'name' => 'Hofladen Versmold',
          'address' => { 'addressLocality' => 'Versmold', 'name' => 'Tim Meier' }
        },
        'line' => 'LINESTRING Z (8.18 52.06 70.0, 8.19 52.07 71.0)',
        'alternateName' => 'POLYGON (Live)',
        'cc:license' => 'https://creativecommons.org/licenses/by-sa/4.0/',
        'dc:slug' => 'tims-landbau',
        'dc:contentScore' => [{ '@type' => 'PropertyValue', 'value' => 72.0 }]
      }.freeze

      test 'the model reads what speaks about the subject' do
        assert_equal(
          {
            '@type' => ['Place', 'TouristAttraction', 'dcls:POI'],
            'dc:classification' => [{ 'skos:prefLabel' => 'Hofladen' }],
            'name' => 'Tims Landbau',
            'description' => 'Herzlich Willkommen bei Tim`s Landbau Hof & Laden',
            # a timestamp of the subject, unlike a concept's dct:modified
            'startDate' => '2026-11-01T10:00:00.000+01:00',
            # a term of pending.schema.org (datacycle-schema-tourism), not a link: without it an
            # online event's text would not know it is online
            'eventAttendanceMode' => 'OfflineEventAttendanceMode',
            'isAccessibleForFree' => false,
            # no contact person, mail, phone, fax or coordinates, here or in an included content: a
            # text quotes none, and the contact person, the address's name, read as the owner
            'address' => { 'addressLocality' => 'Versmold' },
            # the elevation is the place's, which a text about a hut does quote
            'geo' => { 'elevation' => 1350.0 },
            # the days are schema.org terms, not links: without them the hours would read as daily
            'openingHoursSpecification' => [{ 'opens' => '09:00', 'closes' => '18:00', 'dayOfWeek' => ['Monday', 'PublicHolidays'] }],
            'location' => { 'name' => 'Hofladen Versmold', 'address' => { 'addressLocality' => 'Versmold' } },
            # looks like WKT, but is a title: only a geometry that parses is left out
            'alternateName' => 'POLYGON (Live)'
          },
          source_of(DOCUMENT)
        )
      end

      TYPES = { 'description' => { 'length' => 'ein bis drei Sätze' }, 'text' => { 'length' => 'höchstens fünf Absätze' }, 'directions' => { 'length' => 'zwei Sätze' } }.freeze
      BlockType = Struct.new(:internal_name, :description, :uri, keyword_init: true)

      # +global+ stands in for the feature-wide configuration of features.yml; what a template and
      # its attributes set themselves is read for real (Feature::Base#own_configuration)
      def instructions_with(content, key, global: { 'types' => TYPES })
        PIXIE.stub(:configuration, ->(c = nil, k = nil) { c ? global.merge(PIXIE.own_configuration(c, k)) : global }) { PIXIE.instructions(content, key) }
      end

      # a content whose template, or its attribute +key+, sets its own description_pixie
      # configuration, as an event's description sets its own length
      def with_own(content, key, features)
        schema = content.schema.deep_dup
        (key ? schema['properties'][key] : schema)['features'] = { 'description_pixie' => features }
        content.define_singleton_method(:schema) { schema }
        content
      end

      # a description block as an embedded content, which a save would make it
      def block(type:, name: nil)
        block = DataCycleCore::Thing.new(template_name: 'Ergänzende Information', content_type: 'embedded')
        block.define_singleton_method(:type_of_information) { Array.wrap(type) }
        block.define_singleton_method(:name) { name }
        block
      end

      test 'a flat text gets the instructions of its kind, over the feature-wide ones and under its own' do
        poi = DataCycleCore::Thing.new(template_name: 'POI')
        global = { 'types' => TYPES, 'length' => 'so lang wie nötig', 'tone' => 'sachlich' }

        assert_equal 'ein bis drei Sätze', instructions_with(poi, 'description', global:)[:length]
        assert_equal 'höchstens fünf Absätze', instructions_with(poi, 'text', global:)[:length]
        assert_equal 'sachlich', instructions_with(poi, 'description', global:)[:tone]
        # a text of no kind keeps the feature-wide length
        assert_equal 'so lang wie nötig', instructions_with(poi, 'name', global:)[:length]
        # an event's description is its long text, and says so itself
        event = with_own(DataCycleCore::Thing.new(template_name: 'POI'), 'description', { 'length' => 'höchstens drei Absätze' })

        assert_equal 'höchstens drei Absätze', instructions_with(event, 'description', global:)[:length]
      end

      test 'a description block is written for its type, which is its purpose' do
        directions = block(type: BlockType.new(internal_name: 'directions', description: '<p>Anreise</p>'), name: 'Mit dem Rad')
        instructions = instructions_with(directions, 'description')

        # the block's text field is just "Text": what it is for is the block's type
        assert_equal 'directions, Anreise: Mit dem Rad', instructions[:purpose]
        assert_equal 'zwei Sätze', instructions[:length]
        # a purpose set for the block is the one it gets
        assert_equal 'Wegbeschreibung', instructions_with(with_own(directions, 'description', { 'purpose' => 'Wegbeschreibung' }), 'description')[:purpose]
      end

      test 'a saved description block reads its type from its concept' do
        type = build_concept(DataCycleCore::ConceptScheme.find_by!(name: 'Informationstypen'), 'directions')
        type.update!(internal_name: 'directions', description_i18n: { 'de' => 'Anreise' })
        poi = DataCycleCore::TestPreparations.create_content(template_name: 'POI', data_hash: { name: 'Hochsteinalm mit Anfahrt', additional_information: [{ name: 'Mit dem Rad', type_of_information: [type.id] }] })
        instructions = instructions_with(poi.additional_information.first, 'description')

        assert_equal 'directions, Anreise: Mit dem Rad', instructions[:purpose]
        assert_equal 'zwei Sätze', instructions[:length]
      end

      test 'a description block without a type is written for its name' do
        # most blocks carry no type: their name tells them apart
        parking = instructions_with(block(type: nil, name: 'Parken'), 'description', global: { 'types' => TYPES.merge('Parken' => { 'length' => 'ein Satz' }) })

        assert_equal 'Parken', parking[:purpose]
        assert_equal 'ein Satz', parking[:length]
      end

      test 'a description block without type and name gets no type of text by its attribute key' do
        instructions = instructions_with(block(type: nil), 'description')

        # its text attribute is called description, which is the teaser's type of a flat attribute
        assert_nil instructions[:length]
        assert_nil instructions[:purpose]
      end

      test 'a description block is written from the whole content it is part of' do
        # a name of its own: create_content answers an existing POI for the same one
        poi = DataCycleCore::TestPreparations.create_content(template_name: 'POI', data_hash: { name: 'Hochsteinalm mit Anreise', additional_information: [{ name: 'Anreise', description: 'Mit dem Rad über den Uferweg.' }] })
        directions = poi.additional_information.first

        # by id: Thing#== is DuplicateCandidate#<=>, which holds a block and its POI equal
        assert_equal poi.id, directions.embedding_owner.id
        assert_equal poi.id, poi.embedding_owner.id

        PIXIE.stub(:configuration, ->(*) { { 'include' => ['dc:additionalInformation'] } }) do
          source = JSON.parse(PIXIE.source_data(directions, 'de'))

          assert_equal 'Hochsteinalm mit Anreise', source['name']
          assert_equal 'Mit dem Rad über den Uferweg.', source.dig('dc:additionalInformation', 0, 'description')
        end
      end

      test 'a document of references and a name only is not written from' do
        # an image that was not included is a bare reference, which drops out
        assert_nil source_of({ '@id' => 'x', '@type' => ['Place'], 'name' => 'TEST POI', 'image' => [{ '@id' => 'y', '@type' => 'ImageObject' }] })
      end
    end
  end
end
