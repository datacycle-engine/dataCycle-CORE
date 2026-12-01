# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # #49844: the semantic similarity primitive - Filter::Common::Embedding#similar_to and
  # Sortable::Semantic#sort_similarity_semantic - against real embeddings rows.
  class EmbeddingSimilarityTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @embedding_before_state = DataCycleCore.features[:embedding].deep_dup
      DataCycleCore.features[:embedding][:enabled] = true
      Feature::Embedding.reload

      @system = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'Embedding-Test-System') { |s| s.identifier = 'embedding-test-system' }
      @other_system = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'Embedding-Other-System') { |s| s.identifier = 'embedding-other-system' }

      # 3 dimensions keep the cosine distances obvious: identical -> 0, orthogonal -> 1.
      @source = create_embedded_content('Source', [1.0, 0.0, 0.0], @system)
      @same = create_embedded_content('Same', [1.0, 0.0, 0.0], @system)
      @orthogonal = create_embedded_content('Orthogonal', [0.0, 1.0, 0.0], @system)
      @without_embedding = create_content('Artikel', { name: "Similarity Without #{SecureRandom.hex(6)}" })
      @other_space = create_embedded_content('OtherSpace', [1.0, 0.0, 0.0], @other_system)
    end

    after(:all) do
      DataCycleCore.features = DataCycleCore.features.except(:embedding)
        .merge({ embedding: @embedding_before_state })
      Feature::Embedding.reload
    end

    def create_embedded_content(label, vector, external_system)
      content = create_content('Artikel', { name: "Similarity #{label} #{SecureRandom.hex(6)}" })
      DataCycleCore::Embedding.create!(thing: content, external_system:, embedding: vector, dimensions: vector.size)
      content
    end

    # The space the embedding feature names for a content - in a project the text space or the
    # image space - which a source content is compared in when the caller names none.
    def with_configured_space(space = @system, &)
      Feature::Embedding.stub(:external_source, ->(_content = nil) { space }, &)
    end

    def similar_to(value, space: @system)
      with_configured_space(space) { DataCycleCore::Filter::Search.new(locale: [:de]).similar_to(value) }
    end

    def sort_similarity_semantic(query, ordering, value, space: @system)
      with_configured_space(space) { query.sort_similarity_semantic(ordering, value) }
    end

    test 'similar_to a thing returns the neighbours in the same vector space' do
      ids = similar_to({ 'thing' => @source.id }).pluck(:id)

      assert_includes ids, @same.id
      assert_includes ids, @orthogonal.id
    end

    test 'similar_to excludes the source content itself' do
      assert_not_includes similar_to({ 'thing' => @source.id }).pluck(:id), @source.id
    end

    test 'similar_to excludes contents without an embedding' do
      assert_not_includes similar_to({ 'thing' => @source.id }).pluck(:id), @without_embedding.id
    end

    test 'similar_to never mixes two external systems' do
      assert_not_includes similar_to({ 'thing' => @source.id }).pluck(:id), @other_space.id

      other = similar_to({ 'vector' => [1.0, 0.0, 0.0], 'external_system' => @other_system.identifier }).pluck(:id)

      assert_equal [@other_space.id], other
    end

    # After a provider switch a content carries a row in the old space and one in the new space;
    # the old row is the older one, so "the content's first row" would keep every similarity
    # query in the space that is being retired.
    test 'similar_to compares a source in its configured space, not in its oldest one' do
      old_system = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'Embedding-Old-System') { |s| s.identifier = 'embedding-old-system' }
      DataCycleCore::Embedding.create!(thing: @source, external_system: old_system, embedding: [0.0, 1.0, 0.0], dimensions: 3, created_at: 1.year.ago)
      old_neighbour = create_embedded_content('OldNeighbour', [0.0, 1.0, 0.0], old_system)

      ids = similar_to({ 'thing' => @source.id }, space: @system).pluck(:id)

      assert_includes ids, @same.id
      assert_not_includes ids, old_neighbour.id

      old_ids = similar_to({ 'thing' => @source.id }, space: old_system).pluck(:id)

      assert_includes old_ids, old_neighbour.id, 'the configured space decides, not the age of a row'
      assert_not_includes old_ids, @same.id
    end

    test 'similar_to yields nothing when the configured space holds no vector of the source' do
      assert_empty similar_to({ 'thing' => @source.id }, space: @other_system).pluck(:id)
      assert_empty similar_to({ 'thing' => @source.id }, space: nil).pluck(:id), 'a content the feature names no space for'
    end

    test 'similar_to honours max_distance' do
      ids = similar_to({ 'thing' => @source.id, 'max_distance' => 0.5 }).pluck(:id)

      assert_includes ids, @same.id
      assert_not_includes ids, @orthogonal.id
    end

    # #47880: "Ähnliche Bilder" leaves out what the duplicate check would report, so both read
    # one bound - the space's duplicate_max_distance - from opposite sides.
    test 'similar_to honours min_distance' do
      ids = similar_to({ 'thing' => @source.id, 'min_distance' => 0.1 }).pluck(:id)

      assert_not_includes ids, @same.id
      assert_includes ids, @orthogonal.id
    end

    # Created farther first, so an answer in the order the rows were written would fail.
    test 'neighbour distances answer the nearest first, with their distance' do
      farther = create_embedded_content('Farther', [0.8, 0.6, 0.0], @system)
      nearer = create_embedded_content('Nearer', [0.96, 0.28, 0.0], @system)
      distances = with_configured_space { DataCycleCore::EmbeddingSimilarity.build({ 'thing' => @source.id, 'max_distance' => 0.5 }).neighbour_distances }

      assert_equal [@same.id, nearer.id, farther.id], distances.map(&:first)
      assert_in_delta 0.0, distances.first.last, 0.0001
      assert_in_delta 0.04, distances.second.last, 0.0001
    end

    # #47886: the duplicate check of a content with a radius or a schedule names its candidates
    # itself, so the answer is every one of them within the bounds - however many lie closer in the
    # whole space, and whatever :similar_to_limit: says.
    test 'distances among given contents ignore the top-k limit and keep the bounds' do
      nearer = create_embedded_content('AmongNearer', [0.96, 0.28, 0.0], @system)
      farther = create_embedded_content('AmongFarther', [0.8, 0.6, 0.0], @system)
      among = DataCycleCore::Thing.where(id: [@source.id, nearer.id, farther.id, @orthogonal.id, @other_space.id])

      distances = with_configured_space do
        DataCycleCore::EmbeddingSimilarity.stub(:configuration, { similar_to_limit: 1 }) do
          DataCycleCore::EmbeddingSimilarity.build({ 'thing' => @source.id, 'max_distance' => 0.5 }).distances_among(among)
        end
      end

      assert_equal [nearer.id, farther.id], distances.map(&:first), 'nearest first, without the source, the far one and the other space'
      assert_in_delta 0.04, distances.first.last, 0.0001
    end

    # Ordered by distance, the statement would be one an HNSW index can answer - with at most
    # hnsw.ef_search rows, or as many as an iterative scan reaches - where every given content is
    # to be compared.
    test 'distances among given contents are sorted after the query, not by it' do
      statements = []
      ActiveSupport::Notifications.subscribed(->(*, payload) { statements << payload[:sql] }, 'sql.active_record') do
        with_configured_space do
          DataCycleCore::EmbeddingSimilarity.build({ 'thing' => @source.id }).distances_among(DataCycleCore::Thing.where(id: @same.id))
        end
      end

      assert_equal 1, statements.grep(/<=>/).size
      assert_empty statements.grep(/<=>/).grep(/ORDER BY/i)
    end

    test 'an unresolvable source has no distances among contents' do
      assert_empty DataCycleCore::EmbeddingSimilarity.new({ 'thing' => @without_embedding.id }).distances_among(DataCycleCore::Thing.all)
    end

    # Where a duplicate ends and "similar" stops is a property of the model, so both bounds live on
    # the space's external system and move with it on a switch.
    test 'the distance bounds of a space come from its external system' do
      space = DataCycleCore::ExternalSystem.new(default_options: { 'duplicate_max_distance' => '0.05', 'similar_max_distance' => 0.3, 'query_max_distance' => 0.63 })

      assert_in_delta 0.05, DataCycleCore::EmbeddingSimilarity.duplicate_max_distance(space)
      assert_in_delta 0.3, DataCycleCore::EmbeddingSimilarity.similar_max_distance(space)
      assert_in_delta 0.63, DataCycleCore::EmbeddingSimilarity.query_max_distance(space)
      assert_in_delta 0.1, DataCycleCore::EmbeddingSimilarity.duplicate_max_distance(@system), 0.0001, 'the PixieLens value, unless a space says otherwise'
      assert_nil DataCycleCore::EmbeddingSimilarity.similar_max_distance(@system)
      assert_nil DataCycleCore::EmbeddingSimilarity.query_max_distance(@system)
    end

    # One score for both lists of #47880: the duplicate check's and the one under a similar image.
    test 'the score of a distance is the cosine similarity in percent' do
      assert_equal 100, DataCycleCore::EmbeddingSimilarity.score(0.0)
      assert_equal 86, DataCycleCore::EmbeddingSimilarity.score(0.136)
      assert_equal 0, DataCycleCore::EmbeddingSimilarity.score(1.0)
    end

    test 'similar_to a raw vector is compared in the space it names' do
      ids = similar_to({ 'vector' => [1.0, 0.0, 0.0], 'external_system' => @system.id }).pluck(:id)

      assert_includes ids, @source.id
      assert_includes ids, @same.id
      assert_not_includes ids, @other_space.id
    end

    # A filter that was asked for and cannot be satisfied answers with nothing. Returning the
    # query untouched would answer a similarity search with the whole catalogue - and, because
    # SortParamTransformations injects the semantic sort whenever the filter is present, without
    # any ORDER BY either.
    test 'similar_to yields nothing when the named source cannot be resolved' do
      assert_empty similar_to({ 'thing' => @without_embedding.id }).pluck(:id)
      assert_empty similar_to({ 'thing' => SecureRandom.uuid }).pluck(:id)
      assert_empty similar_to({ 'query' => 'Burg' }).pluck(:id), 'no provider answers embed_text in this environment'
    end

    test 'similar_to leaves the query alone when no source was named at all' do
      query = DataCycleCore::Filter::Search.new(locale: [:de])

      assert_equal query.query.to_sql, query.similar_to({}).query.to_sql
    end

    # sort=similarity.semantic(Burg) hands the sort a String, and the same value reaches the
    # filter through a hand-written f[0][v]=Burg.
    test 'a value that is not a hash names no source' do
      query = DataCycleCore::Filter::Search.new(locale: [:de])

      assert_equal query.query.to_sql, query.similar_to('Burg').query.to_sql
      assert_equal query.query.to_sql, query.similar_to(nil).query.to_sql
    end

    # StoredFilter#apply_single_filter! reaches similar_to with no contract in between, so the
    # configured maximum is a ceiling rather than a default: an uncapped LIMIT would sort the
    # whole embeddings table per request, and a negative one is a PG error.
    test 'similar_to clamps the limit to the configured maximum' do
      assert_match(/LIMIT 1000\) nearest/, similar_to({ 'thing' => @source.id, 'limit' => 99_999_999 }).query.to_sql)
      assert_match(/LIMIT 1\) nearest/, similar_to({ 'thing' => @source.id, 'limit' => -1 }).query.to_sql)
      assert_match(/LIMIT 1000\) nearest/, similar_to({ 'thing' => @source.id, 'limit' => 'nonsense' }).query.to_sql)
      assert_match(/LIMIT 5\) nearest/, similar_to({ 'thing' => @source.id, 'limit' => 5 }).query.to_sql)
    end

    test 'similar_to refuses a vector that is not a list of numbers' do
      things = DataCycleCore::Thing.count

      assert_empty similar_to({ 'vector' => ["1'; DROP TABLE things; --"], 'external_system' => @system.id }).pluck(:id)
      assert_equal things, DataCycleCore::Thing.count, 'things table must be untouched'

      # An empty or oversized vector would match no row of this 3-dimensional space anyway, so the
      # source itself is asked whether it can be compared.
      [[], Array.new(2001, 0.1)].each do |vector|
        assert_not_predicate DataCycleCore::EmbeddingSimilarity.build({ 'vector' => vector, 'external_system' => @system.id }), :resolvable?, "#{vector.size} elements"
      end
    end

    # pgvector stores float4 and rejects NaN and Infinity; such a literal would raise at plan time
    # and answer a 500 instead of nothing.
    test 'similar_to refuses values pgvector cannot hold' do
      ['NaN', 'Infinity', '1e400', '1e39'].each do |value|
        assert_empty similar_to({ 'vector' => [value, 0], 'external_system' => @system.id }).pluck(:id), value
      end
    end

    # A stored filter reaches similar_to without the API contract, so `thing` and `external_system`
    # can arrive as anything a request can encode.
    test 'similar_to refuses a source that is not a uuid' do
      assert_empty similar_to({ 'thing' => [@source.id, @same.id], 'external_system' => @system.id }).pluck(:id)
      assert_empty similar_to({ 'thing' => 'not-a-uuid' }).pluck(:id)
      assert_empty similar_to({ 'vector' => [1.0, 0.0, 0.0], 'external_system' => { 'name' => @system.name } }).pluck(:id)
    end

    # A space the caller names is the only one asked: answering from the configured space instead
    # would serve - and, for a term, pay - a space nobody asked for.
    test 'similar_to yields nothing for a named space that does not exist' do
      calls = 0
      embed = lambda { |**|
        calls += 1
        { 'embedding' => [1.0, 0.0, 0.0], 'dimensions' => 3 }
      }

      Feature::Embedding.stub(:embed_text, embed) do
        assert_empty similar_to({ 'thing' => @source.id, 'external_system' => 'no-such-space' }).pluck(:id)
        assert_empty similar_to({ 'query' => 'Burg', 'external_system' => 'no-such-space' }).pluck(:id)
      end

      assert_equal 0, calls
    end

    # The sort and the filter of one request resolve the same term; a failing provider is asked
    # once, not once each, and not again for a minute.
    test 'a term the provider could not embed is not asked again at once' do
      Rails.cache.clear
      calls = 0
      failing = lambda { |**|
        calls += 1
        raise Faraday::TimeoutError
      }

      Feature::Embedding.stub(:embed_text, failing) do
        2.times { assert_empty similar_to({ 'query' => 'Burg', 'external_system' => @system.id }).pluck(:id) }
      end

      assert_equal 1, calls
    end

    test 'an unresolvable source has no neighbour distances' do
      distances = with_configured_space { DataCycleCore::EmbeddingSimilarity.build({ 'thing' => @without_embedding.id }).neighbour_distances }

      assert_empty distances
    end

    test 'similar_to is a no-op while the feature is disabled' do
      DataCycleCore.features[:embedding][:enabled] = false
      Feature::Embedding.reload
      query = DataCycleCore::Filter::Search.new(locale: [:de])

      assert_equal query.query.to_sql, query.similar_to({ 'thing' => @source.id }).query.to_sql
    ensure
      DataCycleCore.features[:embedding][:enabled] = true
      Feature::Embedding.reload
    end

    # The partial HNSW index is on (embedding::vector(N)) with a WHERE on the space, so the
    # subquery has to repeat the cast and the space and stay a top-k query; without the LIMIT
    # pgvector falls back to a sequential scan over the whole table. A distance bound sits outside
    # the top-k: inside it, an iterative scan would keep walking the graph for rows the bound then
    # discards, up to hnsw.max_scan_tuples, whenever fewer than k rows lie within it.
    test 'similar_to emits a top-k subquery the partial HNSW index can serve' do
      sql = similar_to({ 'thing' => @source.id, 'max_distance' => 0.5 }).query.to_sql

      assert_includes sql, '::vector(3)'
      assert_includes sql, "embeddings.external_system_id = '#{@system.id}' AND embeddings.dimensions = 3"
      assert_match(/LIMIT 1000\) nearest WHERE nearest.distance <= 0.5/, sql)
    end

    test 'the vector index of a space is keyed by the distance expression it is queried by' do
      assert_includes DataCycleCore::Embedding.indexable_spaces, [@system.id, 3]

      statement = DataCycleCore::Embedding.vector_index_statement(@system.id, 3, concurrently: false)

      assert_includes statement, "index_embeddings_hnsw_#{@system.id.delete('-')}_3"
      assert_includes statement, 'USING hnsw ((embedding::vector(3)) vector_cosine_ops)'
      assert_includes statement, "WHERE external_system_id = '#{@system.id}' AND dimensions = 3"
      assert_includes similar_to({ 'thing' => @source.id }).query.to_sql, 'embedding::vector(3) <=>'
    end

    # Text and image space share a length (768), so an index per length would make every query of
    # one space walk the other's vectors and discard them, and a retired space could not be
    # dropped on its own.
    test 'two spaces of the same length get an index each' do
      assert_includes DataCycleCore::Embedding.indexable_spaces, [@other_system.id, 3]
      assert_not_equal DataCycleCore::Embedding.vector_index_name(@system.id, 3), DataCycleCore::Embedding.vector_index_name(@other_system.id, 3)
    end

    test 'an index statement refuses a space that is not a uuid' do
      assert_raises(ArgumentError) { DataCycleCore::Embedding.vector_index_statement("x'; DROP TABLE things; --", 3) }
    end

    # pgvector rejects an hnsw index past 2000 dimensions, so a model like text-embedding-3-large
    # (3072) must be skipped rather than abort the whole run.
    test 'a vector length pgvector cannot index is left out' do
      oversized = create_content('Artikel', { name: "Similarity Oversized #{SecureRandom.hex(6)}" })
      DataCycleCore::Embedding.create!(thing: oversized, external_system: @system, embedding: Array.new(3072, 0.1), dimensions: 3072)

      assert_not_includes DataCycleCore::Embedding.indexable_spaces, [@system.id, 3072]
    ensure
      oversized&.destroy
    end

    # Both FK columns are NOT NULL, so CollectionProxy#delete_all must not fall back to its default
    # :nullify - `thing.embeddings.delete_all` would then raise PG::NotNullViolation instead of
    # removing the rows.
    test "a content's embeddings.delete_all deletes the rows instead of nullifying them" do
      content = create_embedded_content('Deletable', [1.0, 0.0, 0.0], @system)

      assert_equal 1, content.embeddings.count
      assert_nothing_raised { content.embeddings.delete_all }
      assert_equal 0, DataCycleCore::Embedding.where(thing_id: content.id).count
    end

    test 'creating the vector indexes is idempotent' do
      name = DataCycleCore::Embedding.vector_index_name(@system.id, 3)
      names = DataCycleCore::Embedding.create_vector_indexes!(concurrently: false)

      assert_includes names, name
      assert_equal names, DataCycleCore::Embedding.create_vector_indexes!(concurrently: false)
      assert_includes DataCycleCore::Embedding.connection.select_values("SELECT indexname FROM pg_indexes WHERE tablename = 'embeddings'"), name
      assert_empty DataCycleCore::Embedding.invalid_vector_indexes
    ensure
      drop_test_indexes
    end

    test 'dropping the indexes of one space leaves the other spaces alone' do
      DataCycleCore::Embedding.create_vector_indexes!(concurrently: false)

      dropped = DataCycleCore::Embedding.drop_vector_indexes!(@other_system.id, concurrently: false)
      present = DataCycleCore::Embedding.connection.select_values("SELECT indexname FROM pg_indexes WHERE tablename = 'embeddings'")

      assert_equal [DataCycleCore::Embedding.vector_index_name(@other_system.id, 3)], dropped
      assert_includes present, DataCycleCore::Embedding.vector_index_name(@system.id, 3)
      assert_not_includes present, DataCycleCore::Embedding.vector_index_name(@other_system.id, 3)
    ensure
      drop_test_indexes
    end

    # The acceptance criterion the ticket states. A handful of fixture rows are cheaper to sort
    # than to look up, so the planner is denied the sort rather than the seq scan: what has to be
    # proven is that the ORDER BY expression is the index's key, not which plan Postgres prefers
    # at this size.
    test 'the similarity subquery plans as an index scan on the index of its space' do
      connection = DataCycleCore::Embedding.connection
      DataCycleCore::Embedding.create_vector_indexes!(concurrently: false)
      connection.execute('SET LOCAL enable_sort = off')
      sql = with_configured_space { DataCycleCore::EmbeddingSimilarity.build({ 'thing' => @source.id }).nearest_thing_ids_sql }

      plan = connection.select_values("EXPLAIN #{sql}").join("\n")

      assert_includes plan, "Index Scan using #{DataCycleCore::Embedding.vector_index_name(@system.id, 3)}"
      assert_includes plan, 'Order By: ((embedding)::vector(3) <=>'
    ensure
      connection.execute('SET LOCAL enable_sort = on')
      drop_test_indexes
    end

    # Without the index every query is exact; with it, a connection that stops HNSW scans at their
    # candidate list would answer every similarity query and duplicate check with at most 40.
    test 'creating the vector indexes is refused while hnsw.iterative_scan is off' do
      connection = DataCycleCore::Embedding.connection
      connection.execute('SET LOCAL hnsw.iterative_scan = off')

      assert_raises(DataCycleCore::Embedding::IterativeScanDisabled) { DataCycleCore::Embedding.create_vector_indexes!(concurrently: false) }
      assert_not_includes connection.select_values("SELECT indexname FROM pg_indexes WHERE tablename = 'embeddings'"), DataCycleCore::Embedding.vector_index_name(@system.id, 3)
    ensure
      connection&.execute("SET LOCAL hnsw.iterative_scan = #{DataCycleCore::Embedding::ITERATIVE_SCAN}")
    end

    # Without hnsw.iterative_scan an HNSW scan ends once its candidate list - hnsw.ef_search, 40
    # by default - is used up, so a top-1000 query answers at most 40 rows however many match.
    # The dummy app's database.yml sets it under `variables:`, as core's template does a project's.
    # The plan is asserted too: enable_seqscan = off only penalizes a sequential scan, which would
    # answer all 49 whether or not the index stops early.
    test 'a space with more vectors than ef_search answers all of them through the index' do
      assert_predicate DataCycleCore::Embedding, :iterative_scan_enabled?

      crowded = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'Embedding-Crowded-System') { |s| s.identifier = 'embedding-crowded-system' }
      contents = Array.new(50) { |i| create_embedded_content("Crowded#{i}", [1.0, i / 50.0, 0.0], crowded) }
      connection = DataCycleCore::Embedding.connection
      DataCycleCore::Embedding.create_vector_indexes!(concurrently: false)
      connection.execute('SET LOCAL enable_sort = off')
      connection.execute('SET LOCAL enable_seqscan = off')

      sql = DataCycleCore::EmbeddingSimilarity.build({ 'thing' => contents.first.id, 'external_system' => crowded.id }).nearest_thing_ids_sql

      assert_includes connection.select_values("EXPLAIN #{sql}").join("\n"), "Index Scan using #{DataCycleCore::Embedding.vector_index_name(crowded.id, 3)}"
      assert_equal 49, connection.select_values(sql).size

      connection.execute('SET LOCAL hnsw.iterative_scan = off')

      assert_operator connection.select_values(sql).size, :<, 49, 'without iterative scans the index stops at hnsw.ef_search'
    ensure
      connection&.execute("SET LOCAL hnsw.iterative_scan = #{DataCycleCore::Embedding::ITERATIVE_SCAN}")
      connection&.execute('SET LOCAL enable_sort = on')
      connection&.execute('SET LOCAL enable_seqscan = on')
      drop_test_indexes
    end

    test 'sort_similarity_semantic orders by ascending distance' do
      query = similar_to({ 'thing' => @source.id })
      ids = sort_similarity_semantic(query, 'ASC', { 'thing' => @source.id }).pluck(:id)

      assert_equal [@same.id, @orthogonal.id], ids
    end

    test 'sort_similarity_semantic reversed puts the most distant first' do
      query = similar_to({ 'thing' => @source.id })
      ids = sort_similarity_semantic(query, 'DESC', { 'thing' => @source.id }).pluck(:id)

      assert_equal [@orthogonal.id, @same.id], ids
    end

    # Like the other sorts, a semantic sort with nothing to order by leaves the query alone, so
    # apply_order_parameters! moves on to the next sort - the fulltext relevance, or an explicit name.
    test 'sort_similarity_semantic leaves the query alone when it cannot order by distance' do
      query = DataCycleCore::Filter::Search.new(locale: [:de])

      assert_same query, query.sort_similarity_semantic('ASC', {})
      assert_same query, query.sort_similarity_semantic('ASC', 'Burg')
    end

    # sort_similarity is aliased to the fulltext relevance sort, so the semantic one cannot use
    # that name - a collision would silently replace the fulltext ordering.
    test 'the semantic sort does not collide with the fulltext relevance sort' do
      query = DataCycleCore::Filter::Search.new(locale: [:de])

      assert_respond_to query, :sort_similarity
      assert_respond_to query, :sort_similarity_semantic
      assert_not_equal query.method(:sort_similarity).original_name, query.method(:sort_similarity_semantic).original_name
    end

    private

    def drop_test_indexes
      [@system, @other_system].each { |system| DataCycleCore::Embedding.drop_vector_indexes!(system.id, concurrently: false) }
      crowded = DataCycleCore::ExternalSystem.find_by(identifier: 'embedding-crowded-system')
      DataCycleCore::Embedding.drop_vector_indexes!(crowded.id, concurrently: false) if crowded
    end
  end
end
