# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class SearchTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @things = DataCycleCore::Thing.count
      create_content('Artikel', { name: 'AAA' })
      create_content('Artikel', { name: 'HEADLINE 1', tags: get_concept_ids('Tags', ['Tag 3']) })
      create_content('Artikel', { name: 'HEADLINE 2', tags: get_concept_ids('Tags', ['Tag 2', 'Nested Tag 1']) })
      create_content('Artikel', { name: 'HEADLINE 3', tags: get_concept_ids('Tags', ['Tag 3', 'Tag 2']) })
      create_content('Örtlichkeit', { name: 'PLACE 1', location: RGeo::Geographic.spherical_factory(srid: 4326).point(10, 10) })
      create_content('Event', { name: 'DDD', overlay: [{ name: 'EEE' }], sub_event: [{ name: 'FFF' }] })

      validity_period = { valid_from: Date.current.to_s, valid_until: Date.current.to_s }
      multiling = create_content('Artikel', { name: 'XYZ de', validity_period: })
      multiling.external_source_id = DataCycleCore::ExternalSystem.find_by(identifier: 'remote-system').id
      multiling.created_by = DataCycleCore::User.find_by(email: 'admin@datacycle.at').id
      multiling.save!
      I18n.with_locale(:en) do
        multiling.set_data_hash(data_hash: { name: 'XYZ en', validity_period: }.stringify_keys)
        multiling.save!
      end

      create_content('Artikel', { name: 'inactive article', validity_period: { valid_from: (Date.current - 2.weeks).to_s, valid_until: (Date.current - 1.week).to_s } })
      create_content('Artikel', { name: 'future inactive article', validity_period: { valid_from: (Date.current + 1.week).to_s, valid_until: (Date.current + 2.weeks).to_s } })

      factory3d = RGeo::Geographic.spherical_factory(srid: 4326, has_z_coordinate: true)
      create_content('Tour', { name: 'TOUR 1', line: factory3d.multi_line_string([factory3d.line_string([factory3d.point(10, 10, 0), factory3d.point(20, 20, 0), factory3d.point(30, 30, 0)])]) })

      @alias_id1 = find_alias_ids('Tags', 'Tag 3')
      @alias_id2 = find_alias_ids('Tags', 'Tag 2')

      # SELECT st_Multi(ST_Polygon('LINESTRING(9 9, 25 9, 25 25, 9 25, 9 9)'::geometry, 4326)) as poly;
      DataCycleCore::ConceptPolygon.create(admin_level: 2, geom: RGeo::Cartesian.factory(srid: 4326).parse_wkt('MULTIPOLYGON (((9 9, 25 9, 25 25, 9 25, 9 9)))'), concept_id: @alias_id1[0], id: 1)

      # SELECT st_Multi(ST_Polygon('LINESTRING(40 40, 50 40, 50 50, 40 50, 40 40)'::geometry, 4326)) as poly;
      DataCycleCore::ConceptPolygon.create(admin_level: 2, geom: RGeo::Cartesian.factory(srid: 4326).parse_wkt('MULTIPOLYGON (((40 40, 50 40, 50 50, 40 50, 40 40)))'), concept_id: @alias_id2[0], id: 2)

      perform_enqueued_jobs
    end

    test 'small helper functions' do
      assert_equal(1, DataCycleCore::Filter::Search.new(locale: [:de, :en]).fulltext_search('XYZ').limit(1).count)
      assert_equal(1, DataCycleCore::Filter::Search.new(locale: [:de, :en]).fulltext_search('XYZ').take(1).count)
      assert_equal(0, DataCycleCore::Filter::Search.new(locale: [:de, :en]).fulltext_search('XYZ').offset(1).count)
      assert_equal(0, DataCycleCore::Filter::Search.new(locale: [:de, :en]).fulltext_search('XYZ').skip(1).count)
    end

    test 'find multilingual entries' do
      assert_equal(1, DataCycleCore::Filter::Search.new(locale: [:de]).fulltext_search('XYZ').count)
      assert_equal(1, DataCycleCore::Filter::Search.new(locale: [:en]).fulltext_search('XYZ').count)
      assert_equal(1, DataCycleCore::Filter::Search.new(locale: [:de, :en]).fulltext_search('XYZ').count)
    end

    test 'correctly count multilingual entries' do
      assert_equal(1, DataCycleCore::Filter::Search.new(locale: [:de, :en]).fulltext_search('XYZ').count)
      assert_equal(1, DataCycleCore::Filter::Search.new(locale: [:de, :en]).fulltext_search('XYZ').count)
    end

    test 'correctly filter out multilingual entries' do
      assert_equal(1, DataCycleCore::Filter::Search.new(locale: [:de, :en]).fulltext_search('XYZ').count)
      assert_equal(2, DataCycleCore::Filter::Search.new(locale: [:de, :en]).fulltext_search('XYZ').first.available_locales.count)
    end

    test 'correctly filter out multilingual entries without fulltext search' do
      I18n.with_locale(:en) do
        create_content('Artikel', { name: 'AAA Englisch' })
      end

      assert_equal 10, DataCycleCore::Filter::Search.new(locale: :de).count
      assert_equal 2, DataCycleCore::Filter::Search.new(locale: :en).count
      assert_equal 11, DataCycleCore::Filter::Search.new(locale: nil).count
    end

    test 'finds embedded_data' do
      assert_equal(1, DataCycleCore::Filter::Search.new(locale: [:de]).fulltext_search('EEE').count)
      assert_equal(1, DataCycleCore::Filter::Search.new(locale: [:de]).fulltext_search('FFF').count)
    end

    test 'no search entries' do
      assert_equal(0, DataCycleCore::Thing.joins(:searches).where(searches: { self_contained: true }).where(content_type: 'embedded').count)
    end

    test 'search entries with embedded' do
      assert_equal(2, DataCycleCore::Thing.joins(:searches).where(searches: { self_contained: false }).where(content_type: 'embedded').count)
    end

    # TODO: change this test because with 1 result this test will always rank valid
    test 'supplies a valid ranking' do
      search_for = 'AAA'
      # TODO: refactor order query
      # order_string = DataCycleCore::Filter::Search.get_order_by_query_string(search_for)
      # items = DataCycleCore::Filter::Search.new(locale: [:de, :en]).fulltext_search(search_for).order(order_string)
      items = DataCycleCore::Filter::Search.new(locale: [:de, :en]).fulltext_search(search_for)

      assert_equal(search_for, items.first.name)
    end

    # test 'test method only_frontend_valid (excludes places)' do
    #   articles = @things + 5
    #   items = DataCycleCore::Filter::Search.new(locale: :de)
    #     .concept_ids(find_alias_ids('Inhaltstypen', ['Text']))
    #   assert_equal(articles, items.count)
    #   assert_equal(articles, items.only_frontend_valid.count)
    #   items = DataCycleCore::Filter::Search.new(locale: :de)
    #     .concept_ids(find_alias_ids('Inhaltstypen', ['Text', 'Örtlichkeit']))
    #   assert_equal(articles + 1, items.count)
    #   assert_equal(articles, items.only_frontend_valid.count)
    # end

    test 'test query for external_source' do
      external_source_id = DataCycleCore::ExternalSystem.find_by(identifier: 'remote-system').id
      items = DataCycleCore::Filter::Search.new(locale: :de).external_source(external_source_id)

      assert_equal(1, items.count)

      items = DataCycleCore::Filter::Search.new(locale: :de).not_external_source(external_source_id)

      assert_equal(9, items.count)
    end

    test 'test query for subscriptions' do
      user = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
      user.things_subscribed << DataCycleCore::Thing.where(template_name: 'Artikel').first

      items = DataCycleCore::Filter::Search.new(locale: :de).subscribed_user_id(user.id)

      assert_equal(1, items.count)
    end

    test 'test query for creator' do
      creator_id = DataCycleCore::User.find_by(email: 'admin@datacycle.at').id
      items = DataCycleCore::Filter::Search.new(locale: :de).creator(creator_id)

      assert_equal(1, items.count)
    end

    test 'test query for date_range (created_at)' do
      items = DataCycleCore::Filter::Search.new(locale: :de)
        .date_range({ from: Date.current - 1.day, until: Date.current + 1.day }, 'created_at')

      assert_equal(10, items.count)

      items = DataCycleCore::Filter::Search.new(locale: :de)
        .not_date_range({ from: Date.current - 1.day, until: Date.current + 1.day }, 'created_at')

      assert_equal(0, items.count)
    end

    test 'test query for date_range with a jsonb attribute path' do
      image = create_content('Bild', { name: 'UPLOADED IMAGE', upload_date: Date.current })

      items = DataCycleCore::Filter::Search.new(locale: :de)
        .date_range({ from: Date.current, until: Date.current }, "metadata ->> 'upload_date'")

      assert_equal([image.id], items.pluck(:id))

      items = DataCycleCore::Filter::Search.new(locale: :de)
        .date_range({ from: Date.current + 1.day, until: Date.current + 2.days }, "metadata ->> 'upload_date'")

      assert_equal(0, items.count)
    end

    test 'test query for validity_period' do
      items = DataCycleCore::Filter::Search.new(locale: :de).validity_period({ from: Date.current, until: Date.current })

      assert_equal(8, items.count)

      items = DataCycleCore::Filter::Search.new(locale: :de).not_validity_period({ from: Date.current, until: Date.current })

      assert_equal(2, items.count)
    end

    test 'without_validity_filters turns the validity filters into no-ops' do
      all = DataCycleCore::Filter::Search.new(locale: :de).count
      filter_object = { from: Date.current, until: Date.current }

      DataCycleCore::Filter::Common::Date.without_validity_filters do
        assert_equal(all, DataCycleCore::Filter::Search.new(locale: :de).validity_period(filter_object).count)
        assert_equal(all, DataCycleCore::Filter::Search.new(locale: :de).not_validity_period(filter_object).count)
        assert_equal(all, DataCycleCore::Filter::Search.new(locale: :de).in_validity_period.count)
      end

      # the state is restored afterwards, also when the block raises
      assert_equal(8, DataCycleCore::Filter::Search.new(locale: :de).validity_period(filter_object).count)

      assert_raises(RuntimeError) { DataCycleCore::Filter::Common::Date.without_validity_filters { raise 'boom' } }
      assert_not_predicate DataCycleCore::Filter::Common::Date, :validity_filters_disabled?
    end

    test 'test query for inactive items' do
      items = DataCycleCore::Filter::Search.new(locale: :de).inactive_things({ from: nil, until: DateTime.current.end_of_day })

      assert_equal(2, items.count)

      items = DataCycleCore::Filter::Search.new(locale: :de).inactive_things({ from: nil, until: (Date.current + 3.weeks).end_of_day })

      assert_equal(3, items.count)

      items = DataCycleCore::Filter::Search.new(locale: :de).inactive_things({ from: Date.current.beginning_of_day, until: (Date.current + 3.weeks).end_of_day })

      assert_equal(2, items.count)
    end

    test 'test query for boolean -> duplicate_candidates' do
      assert_predicate DataCycleCore::Feature::DuplicateCandidate, :enabled?

      updates = []
      bild_template = DataCycleCore::ThingTemplate.find_by(template_name: 'Bild')
      updates << { template_name: bild_template.template_name, schema: bild_template.schema.deep_merge('features' => { 'duplicate_candidate' => { 'allowed' => true, 'module' => 'BildPhash' } }) }
      DataCycleCore::ThingTemplate.upsert_all(updates, unique_by: :template_name)

      asset1 = upload_image('test_rgb.jpeg')

      assert_predicate asset1.thumb_preview, :present?
      create_content('Bild', { name: 'Test Bild 1', asset: asset1.id })
      asset2 = upload_image('test_rgb.png')

      assert_predicate asset2.thumb_preview, :present?
      create_content('Bild', { name: 'Test Bild 2', asset: asset2.id })
      asset3 = upload_image('test_rgb.jpeg')

      assert_predicate asset3.thumb_preview, :present?
      image3 = create_content('Bild', { name: 'Test Bild 3', asset: asset3.id })

      DataCycleCore::Thing
        .without_primary_external_origin
        .where(template_name: 'Bild')
        .without_embedded
        .find_each(&:create_duplicate_candidates)

      image3.duplicate_candidates.each { |t| t.thing_duplicate.update(false_positive: true) }

      items = DataCycleCore::Filter::Search.new(locale: :de).boolean('true', 'duplicate_candidates')

      assert_equal(2, items.count)

      items = DataCycleCore::Filter::Search.new(locale: :de).boolean('false', 'duplicate_candidates')

      assert_equal(11, items.count)
    end

    test 'test query for duplicate_candidate_filter' do
      assert_predicate DataCycleCore::Feature::DuplicateCandidate, :enabled?

      updates = []
      place_template = DataCycleCore::ThingTemplate.find_by(template_name: 'Örtlichkeit')
      updates << { template_name: place_template.template_name, schema: place_template.schema.deep_merge('features' => { 'duplicate_candidate' => { 'allowed' => true, 'module' => ['OnlyTitle', 'NameSimilarity'] } }) }
      DataCycleCore::ThingTemplate.upsert_all(updates, unique_by: :template_name)

      DataCycleCore::DataHashService
        .create_internal_object('Örtlichkeit', { datahash: { name: 'Test Örtlichkeit 1' } }, nil)
      DataCycleCore::DataHashService
        .create_internal_object('Örtlichkeit', { datahash: { name: 'Test Örtlichkeit 1' } }, nil)
      DataCycleCore::DataHashService
        .create_internal_object('Örtlichkeit', { datahash: { name: 'Test Örtlichkeit 2' } }, nil)
      perform_enqueued_jobs

      items = DataCycleCore::Filter::Search.new(locale: :de)
        .duplicate_candidate_filter({ 'method' => 'only_title' })

      assert_equal(2, items.count)

      items = DataCycleCore::Filter::Search.new(locale: :de)
        .duplicate_candidate_filter({ 'method' => 'all' })

      assert_equal(3, items.count)

      items = DataCycleCore::Filter::Search.new(locale: :de)
        .duplicate_candidate_filter({ 'method' => 'name_similarity' })

      assert_equal(3, items.count)

      items = DataCycleCore::Filter::Search.new(locale: :de)
        .duplicate_candidate_filter({ 'method' => 'name_similarity', 'min' => 100 })

      assert_equal(2, items.count)
    end

    test 'test query for classification_tree' do
      tree_label_id = DataCycleCore::ConceptScheme.find_by(name: 'Tags').id
      items = DataCycleCore::Filter::Search.new(locale: :de).concept_scheme_ids(tree_label_id)

      assert_equal(3, items.count)

      items = DataCycleCore::Filter::Search.new(locale: :de).not_concept_scheme_ids(tree_label_id)

      assert_equal(7, items.count)
    end

    test 'has method to include joined tables' do
      assert_predicate(DataCycleCore::Filter::Search.new(locale: :de).content_includes, :any?)
    end

    test 'has method to check for validity_period' do
      assert_predicate(DataCycleCore::Filter::Search.new(locale: :de).in_validity_period, :any?)
    end

    test 'has helper for created_at and modified_at' do
      items = DataCycleCore::Filter::Search.new(locale: :de)
      all = items.count

      assert_equal(all, items.created_at({ min: 1.hour.ago.to_s }).count)
      assert_equal(all, items.modified_at({ min: 1.hour.ago.to_s }).count)
    end

    test 'supports geo queries' do
      assert_equal(2, DataCycleCore::Filter::Search.new(locale: :de).within_box(1, 1, 20, 20).count)
    end

    test 'supports geo radius' do
      assert_equal(2, DataCycleCore::Filter::Search.new(locale: :de).geo_radius({ 'lon' => '10', 'lat' => '10', 'distance' => '10' }).count)
    end

    test 'supports geo search within polygon' do
      assert_equal(2, DataCycleCore::Filter::Search.new(locale: :de).geo_within_classification(@alias_id1).count)
      assert_equal(0, DataCycleCore::Filter::Search.new(locale: :de).geo_within_classification(@alias_id2).count)
    end

    test 'supports geo search not within polygon' do
      assert_equal(0, DataCycleCore::Filter::Search.new(locale: :de).not_geo_within_classification(@alias_id1).count)
      assert_equal(2, DataCycleCore::Filter::Search.new(locale: :de).not_geo_within_classification(@alias_id2).count)
    end

    # The planner estimates the search from constant rectangles around the polygon rather than from the
    # polygon subquery it cannot look into (Filter::Common::ConceptArea#estimable_by_polygon_bounds).
    test 'geo search within polygon is estimated from the polygon bounds' do
      sql = DataCycleCore::Filter::Search.new(locale: :de).geo_within_classification(@alias_id1).query.to_sql

      assert_equal 16, sql.scan('"geometries"."geom_simple" && ST_MakeEnvelope(').size
      assert_includes sql, '"geometries"."geom_simple" && ST_MakeEnvelope(21.0, 21.0, 25.0, 25.0, 4326)'
      assert_includes sql, ') AND COALESCE((ST_Intersects('
    end

    test 'geo search within several polygons bounds each of them by its own rectangles' do
      search = DataCycleCore::Filter::Search.new(locale: :de).geo_within_classification(@alias_id1 + @alias_id2)

      assert_includes search.query.to_sql, 'ST_MakeEnvelope(9.0, 9.0, 13.0, 13.0, 4326)'
      assert_includes search.query.to_sql, 'ST_MakeEnvelope(47.5, 47.5, 50.0, 50.0, 4326)'
      assert_equal(2, search.count)
    end

    # The 1,939 rectangles of 135 Verwaltungseinheiten overflowed the stack on data.rlp-tourismus.de.
    test 'geo search within polygons of thousands of rectangles builds its query' do
      concept_id = find_alias_ids('Tags', 'Nested Tag 2').first
      ActiveRecord::Base.connection.execute(<<~SQL.squish)
        INSERT INTO concept_polygons (concept_id, geom, created_at, updated_at)
        SELECT #{ActiveRecord::Base.connection.quote(concept_id)}, ST_MakeEnvelope(n, -80, n + 0.5, -79.5, 4326), now(), now()
        FROM generate_series(1, 150) n
      SQL

      assert_equal(2_400, DataCycleCore::ConceptPolygon.where(concept_id:).bounds.size)
      assert_equal(0, DataCycleCore::Filter::Search.new(locale: :de).geo_within_classification([concept_id]).count)
    end

    test 'geo search within a concept without a polygon matches nothing' do
      assert_equal(0, DataCycleCore::Filter::Search.new(locale: :de).geo_within_classification(find_alias_ids('Tags', 'Nested Tag 1')).count)
    end

    # geom_simple (ST_SimplifyPreserveTopology, 0.00001) drops the vertex at x = 1.000004, so
    # rectangles around geom_simple would end at x = 1.0 and miss the place.
    test 'geo search within polygon finds a place its simplified copy cuts off' do
      concept_id = find_alias_ids('Tags', 'Tag 1').first
      DataCycleCore::ConceptPolygon.create!(concept_id:, geom: RGeo::Cartesian.factory(srid: 4326).parse_wkt('MULTIPOLYGON (((0 0, 1 0, 1.000004 0.5, 1 1, 0 1, 0 0)))'))
      place = create_content('Örtlichkeit', { name: 'PLACE IN SPIKE', location: RGeo::Geographic.spherical_factory(srid: 4326).point(1.000003, 0.5) })

      assert_includes(DataCycleCore::Filter::Search.new(locale: :de).geo_within_classification([concept_id]).query.pluck(:id), place.id)
    end

    # test 'test thesaurus is installed' do
    #   result = ActiveRecord::Base.connection.exec_query("SELECT to_tsvector('german', 'DataCycle') as akronym")
    #   assert_equal("'dc':1", result.first['akronym'])
    # end

    test 'test query for relation_filter' do
      image = create_content('Bild', { name: 'Test Bild Linked' })
      article = create_content('Artikel', { name: 'Test Article Linked', image: [image.id] })

      assert_equal(1, DataCycleCore::Filter::Search.new(locale: :de).like_relation_filter([image.id], 'image').count) # find the article
      assert_equal(article.id, DataCycleCore::Filter::Search.new(locale: :de).like_relation_filter([image.id], 'image').query.first.id) # find the article
      assert_equal(11, DataCycleCore::Filter::Search.new(locale: :de).not_like_relation_filter([image.id], 'image').count) # find all except article
      assert DataCycleCore::Filter::Search.new(locale: :de).not_like_relation_filter([image.id], 'image').query.pluck(:id).exclude?(article.id) # find all except article
    end

    test 'test typeahead, specific language' do
      words_typeahead = DataCycleCore::Filter::Search.new(locale: :en).typeahead('xyz', ['en']).to_a

      assert_equal(3, words_typeahead.size)
      assert_equal('xyz', words_typeahead.first['word'])
      assert_in_delta(0.0, words_typeahead.first['score'])
      assert_equal('xyz-en', words_typeahead.second['word'])
    end

    test 'test typeahead, specific language, typeahead in german' do
      words_typeahead = DataCycleCore::Filter::Search.new(locale: :en).typeahead('xyz', ['de']).to_a

      assert_equal('xyz-de', words_typeahead.second['word'])
    end

    test 'limit for typeahead' do
      words_typeahead = DataCycleCore::Filter::Search.new(locale: :en).typeahead('xyz', ['en'], 1).to_a

      assert_equal(1, words_typeahead.size)
      words_typeahead = DataCycleCore::Filter::Search.new(locale: :en).typeahead('xyz', ['en'], 2).to_a

      assert_equal(2, words_typeahead.size)
      words_typeahead = DataCycleCore::Filter::Search.new(locale: :en).typeahead('xyz', ['en'], 100).to_a

      assert_equal(3, words_typeahead.size)
    end

    test 'sort by type' do
      result = DataCycleCore::Filter::Search.new(locale: :de).sort_type('ASC', ['dcls:Event', 'dcls:Artikel', 'dcls:Tour', 'dcls:Örtlichkeit']).pluck(:template_name).uniq
      expected = ['Event', 'Artikel', 'Tour', 'Örtlichkeit']

      assert_equal(expected, result)

      result = DataCycleCore::Filter::Search.new(locale: :de).sort_type('ASC', ['dcls:Tour', 'dcls:Örtlichkeit', 'dcls:Artikel']).pluck(:template_name).uniq
      expected = ['Tour', 'Örtlichkeit', 'Artikel', 'Event']

      assert_equal(expected, result)
    end

    test 'updated_since_flat filters by the thing\'s own updated_at' do
      total = DataCycleCore::Filter::Search.new(locale: :de).count

      assert_equal(total, DataCycleCore::Filter::Search.new(locale: :de).updated_since_flat(1.year.ago).count)
      assert_equal(0, DataCycleCore::Filter::Search.new(locale: :de).updated_since_flat(1.year.from_now).count)
      assert_equal(total, DataCycleCore::Filter::Search.new(locale: :de).updated_since_flat(nil).count)
    end

    test 'valid_since filters by the cache_valid_since lower bound' do
      total = DataCycleCore::Filter::Search.new(locale: :de).count

      assert_operator(DataCycleCore::Filter::Search.new(locale: :de).valid_since(1.year.ago).count, :<=, total)
      assert_equal(total, DataCycleCore::Filter::Search.new(locale: :de).valid_since(nil).count)
    end

    test 'exclude_ids removes the given ids from the result set' do
      search = DataCycleCore::Filter::Search.new(locale: :de)
      total = search.count
      id = search.query.first.id

      assert_equal(total - 1, DataCycleCore::Filter::Search.new(locale: :de).exclude_ids([id]).count)
      assert_equal(total, DataCycleCore::Filter::Search.new(locale: :de).exclude_ids([]).count)
    end

    test 'with_geom toggles between with and without geometry' do
      total = DataCycleCore::Filter::Search.new(locale: :de).count

      assert_equal(2, DataCycleCore::Filter::Search.new(locale: :de).with_geom('true').count)
      assert_equal(total - 2, DataCycleCore::Filter::Search.new(locale: :de).with_geom('false').count)
    end

    test 'with_external_source toggles between with and without an external system' do
      total = DataCycleCore::Filter::Search.new(locale: :de).count

      assert_equal(1, DataCycleCore::Filter::Search.new(locale: :de).with_external_source('true').count)
      assert_equal(total - 1, DataCycleCore::Filter::Search.new(locale: :de).with_external_source('false').count)
    end

    test 'boolean refuses a method that is no filter' do
      search = DataCycleCore::Filter::Search.new(locale: :de)

      assert_raises(DataCycleCore::Error::Filter::UnknownFilterMethodError) { search.boolean('true', 'not_a_real_filter_method') }
    end

    test 'related_through_attribute switches between exists and not-exists relation filters' do
      total = DataCycleCore::Filter::Search.new(locale: :de).count
      present = DataCycleCore::Filter::Search.new(locale: :de).related_through_attribute('true', 'image')
      absent = DataCycleCore::Filter::Search.new(locale: :de).related_through_attribute('false', 'image')

      assert_kind_of(DataCycleCore::Filter::Search, present)
      assert_kind_of(DataCycleCore::Filter::Search, absent)
      assert_equal(total, present.count + absent.count)
    end

    test 'relation filters traverse content links in both directions' do
      image = create_content('Bild', { name: 'Linked Bild Direction' })
      create_content('Artikel', { name: 'Linking Artikel Direction', image: [image.id] })
      total = DataCycleCore::Filter::Search.new(locale: :de).count

      # forward (A -> B): only the linking article references the image
      assert_equal(1, DataCycleCore::Filter::Search.new(locale: :de).relation_filter([image.id], 'image').count)
      assert_equal(total - 1, DataCycleCore::Filter::Search.new(locale: :de).not_relation_filter([image.id], 'image').count)

      # inverse (B -> A) and (B <- A) variants partition the base set with their negations
      assert_equal(total, DataCycleCore::Filter::Search.new(locale: :de).relation_filter_inv([image.id], 'image').count +
        DataCycleCore::Filter::Search.new(locale: :de).not_relation_filter_inv([image.id], 'image').count)
      assert_equal(total, DataCycleCore::Filter::Search.new(locale: :de).related_to([image.id]).count +
        DataCycleCore::Filter::Search.new(locale: :de).not_related_to([image.id]).count)
      assert_equal(total, DataCycleCore::Filter::Search.new(locale: :de).exists_related_to.count +
        DataCycleCore::Filter::Search.new(locale: :de).not_exists_related_to.count)
    end

    test 'deprecated methods raise DeprecatedMethodError' do
      search = DataCycleCore::Filter::Search.new(locale: :de)

      assert_raises(DataCycleCore::Error::DeprecatedMethodError) { search.modified_since }
      assert_raises(DataCycleCore::Error::DeprecatedMethodError) { search.created_since }
      assert_raises(DataCycleCore::Error::DeprecatedMethodError) { search.exclude_templates_embedded }
      assert_raises(DataCycleCore::Error::DeprecatedMethodError) { DataCycleCore::Filter::Search.get_order_by_query_string('AAA') }
      assert_raises(DataCycleCore::Error::DeprecatedMethodError) { search.distinct_by_content_id }
      assert_raises(DataCycleCore::Error::DeprecatedMethodError) { search.count_distinct }
    end

    test 'related_to_filter_query converts a SystemStackError into a FilterRecursionError' do
      search = DataCycleCore::Filter::Search.new(locale: :de)

      DataCycleCore::StoredFilter.stub(:find_by, ->(*, **) { raise SystemStackError }) do
        assert_raises(DataCycleCore::Error::Filter::FilterRecursionError) do
          search.send(:related_to_filter_query, 'some-filter-id')
        end
      end
    end

    # Companion to the same assertions on the ts_query path in
    # test/models/filter/ts_query_fulltext_search_test.rb. Legacy needs the inline dictionary
    # more than ts_query does: its OR only becomes one BitmapOr over all_text_idx and
    # index_searches_on_words while every branch is indexable, and joining the dictionary back
    # in returns identical rows, so only these assertions would notice.
    test 'legacy fulltext search names the dictionary inline instead of joining pg_dict_mappings' do
      sql = DataCycleCore::Filter::Search.new(locale: [:de]).fulltext_search('HEADLINE').query.to_sql

      assert_includes(sql, "plainto_tsquery(get_dict('de')")
      assert_not_includes(sql, 'pg_dict_mappings')
    end

    test 'legacy fulltext search matches each locale against its own dictionary' do
      sql = DataCycleCore::Filter::Search.new(locale: [:de, :en]).fulltext_search('HEADLINE').query.to_sql

      ['de', 'en'].each do |locale|
        assert_includes(sql, "plainto_tsquery(get_dict('#{locale}')")
        assert_includes(sql, %("searches"."locale" = '#{locale}'))
      end
      assert_not_includes(sql, 'pg_dict_mappings')
    end

    test 'legacy fulltext search over all languages names each configured dictionary inline' do
      search = DataCycleCore::Filter::Search.new(locale: nil).fulltext_search('HEADLINE')
      sql = search.query.to_sql

      I18n.available_locales.each { |locale| assert_includes(sql, "plainto_tsquery(get_dict('#{locale}')") }
      assert_not_includes(sql, 'pg_dict_mappings')
      assert_operator(search.count, :>, 0)
    end

    # The all_text ILIKE branch carries no locale guard of its own: only the searches.locale
    # restriction keeps a row in an unlisted locale out.
    test 'legacy fulltext search over all languages skips rows in a locale the instance does not list' do
      aaa = DataCycleCore::Thing.where(template_name: 'Artikel').find { |thing| thing.name == 'AAA' }
      all_languages = -> { DataCycleCore::Filter::Search.new(locale: nil).fulltext_search('AAA').pluck(:id) }

      assert_includes(all_languages.call, aaa.id)

      DataCycleCore::Search.where(content_data_id: aaa.id).update_all(locale: 'cs')

      assert_not_includes(I18n.available_locales.map(&:to_s), 'cs')
      assert_not_includes(all_languages.call, aaa.id)
    end

    private

    def find_alias_ids(tree_name, *alias_names)
      DataCycleCore::Concept.for_tree(tree_name).with_name(alias_names).pluck(:id)
    end
  end
end
