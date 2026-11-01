# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # #47880: a similar_to filter outside the API - the dashboard filters "Ähnlich zu" and "Bilder zu" -
  # only for a source the viewer may see, read the way the query reads it, and only with the parts a
  # request needs.
  class StoredFilterSimilarityTest < DataCycleCore::TestCases::ActiveSupportTestCase
    REFUSED = DataCycleCore::StoredFilterExtensions::SimilaritySources::REFUSED_SOURCE

    before(:all) do
      @user = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
      @space = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'StoredFilter-Similarity-Space') { |s| s.identifier = 'stored-filter-similarity-space' }
      @image_space = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'StoredFilter-Similarity-Image-Space') { |s| s.identifier = 'stored-filter-similarity-image-space' }
      @visible = pixie_image("Similarity Visible #{SecureRandom.hex(4)}", with_asset: false)
      @hidden = pixie_image("Similarity Hidden #{SecureRandom.hex(4)}", with_asset: false)
      @previous_user_filters = DataCycleCore.user_filters.deep_dup
    end

    after(:all) do
      DataCycleCore.user_filters = @previous_user_filters
    end

    # The viewer's backend user filters leave out @hidden, as a role's filters leave out what it
    # may not see.
    def with_hidden_image
      DataCycleCore.user_filters = {
        tmp_similarity_scope: {
          'segments' => [{ 'name' => 'DataCycleCore::Abilities::Segments::UsersByRole', 'parameters' => [@user.role_name] }],
          'force' => true,
          'scope' => ['backend'],
          'stored_filter' => [{ 't' => 'not_content_ids', 'v' => [@hidden.id] }]
        }
      }
      yield
    ensure
      DataCycleCore.user_filters = @previous_user_filters
    end

    def with_image_space(&)
      Feature::Embedding.stub(:image_external_source, @image_space, &)
    end

    def similarity_filter(value)
      { 'c' => 'a', 'n' => 'similar_to', 't' => 'similar_to', 'v' => value }
    end

    def union_filter(*branches)
      { 'c' => 'a', 'n' => 'Union', 't' => 'union', 'v' => branches }
    end

    def fulltext_filter(term)
      { 'c' => 'a', 'n' => 'Suchbegriff', 't' => 'fulltext_search', 'v' => term }
    end

    def request_filters(*filters)
      with_hidden_image { DataCycleCore::StoredFilter.similarity_request_filters(filters, @user) }
    end

    def request_value(value)
      request_filters(similarity_filter(value)).first&.dig('v')
    end

    test 'a request keeps the source, the space and the bounds of a similarity filter' do
      value = request_value({ 'thing' => @visible.id, 'external_system' => @space.id, 'min_distance' => '0.1', 'max_distance' => '0.3', 'vector' => [1.0, 0.0], 'limit' => '5', 'other' => 'x' })

      assert_equal({ 'thing' => @visible.id, 'external_system' => @space.id, 'min_distance' => '0.1', 'max_distance' => '0.3' }, value)
    end

    # The dashboard filter "Bilder zu" names a term, compared in the image space whichever space the
    # request names: the dashboard offers no other semantic search.
    test 'a request keeps a search term and its bound, in the image space' do
      value = with_image_space { request_value({ 'query' => 'Küche', 'external_system' => @space.id, 'max_distance' => '0.61', 'vector' => [1.0, 0.0], 'limit' => '5' }) }

      assert_equal({ 'query' => 'Küche', 'external_system' => @image_space.id, 'max_distance' => '0.61' }, value)
    end

    test 'a request gives no search term while the imageFinderPixie offers no "Bilder zu"' do
      assert_nil request_value({ 'query' => 'Küche' })
      assert_nil(with_image_space { Feature::ImageFinderPixie.stub(:enabled?, false) { request_value({ 'query' => 'Küche' }) } })
    end

    # Each distinct term costs a provider request, which the request waits for. The "Bilder zu" row
    # gives one, at the top of the search: a further term is dropped, and so is one in a union's
    # branch, which no row builds.
    test 'a request gives one search term, at the top of its search' do
      filters = with_image_space do
        request_filters(
          similarity_filter({ 'query' => 'Küche' }),
          similarity_filter({ 'query' => 'Bad' }),
          union_filter(similarity_filter({ 'query' => 'Garten' }), fulltext_filter('Burg')),
          union_filter({ 'similar_to' => { 'query' => 'Keller' } })
        )
      end

      assert_equal [similarity_filter({ 'query' => 'Küche', 'external_system' => @image_space.id }), union_filter(fulltext_filter('Burg'))], filters
      assert_equal([union_filter(fulltext_filter('Burg'))], with_image_space { request_filters(union_filter(similarity_filter({ 'query' => 'Garten' }), fulltext_filter('Burg'))) })
    end

    # The query reads the content first (EmbeddingSimilarity::SourceResolution), so a content next to
    # a term is checked as any other, and the term, which would never be read, goes.
    test 'a request naming a term and a content checks the content' do
      with_image_space do
        assert_equal REFUSED, request_value({ 'query' => 'Küche', 'thing' => @hidden.id })
        assert_equal REFUSED, request_value({ 'query' => 'Küche', 'thing' => 'not-a-uuid' })
        assert_equal({ 'thing' => @visible.id }, request_value({ 'query' => 'Küche', 'thing' => @visible.id }))
      end
    end

    test 'a request naming a blank term, or a list of terms, gives no similarity filter' do
      with_image_space do
        assert_nil request_value({ 'query' => ' ' })
        assert_nil request_value({ 'query' => ['Küche', 'Bad'] })
        assert_nil request_value({ 'query' => { 'de' => 'Küche' } })
      end
    end

    # A raw vector names nothing a viewer could be refused, but the dashboard has no use for one.
    test 'a request without a content or a term gives no similarity filter' do
      assert_nil request_value({ 'vector' => [1.0, 0.0, 0.0], 'external_system' => @space.id })
    end

    # Refused, the filter stays and finds nothing - as the API answers such a source - and a content
    # that does not exist is answered the same way, so the two cannot be told apart.
    test 'a request naming a content the viewer may not see, or none, finds nothing' do
      assert_equal REFUSED, request_value({ 'thing' => @hidden.id, 'external_system' => @space.id })
      assert_equal REFUSED, request_value({ 'thing' => SecureRandom.uuid, 'external_system' => @space.id })
      assert_equal @visible.id, request_value({ 'thing' => @visible.id, 'external_system' => @space.id })['thing']
    end

    # A list or a hash would let one member pass the check for another.
    test 'a request naming no single content gives no similarity filter' do
      assert_nil request_value({ 'thing' => 'not-a-uuid' })
      assert_nil request_value({ 'thing' => [@visible.id, @hidden.id] })
      assert_nil request_value({ 'thing' => { 'id' => @visible.id } })
    end

    # The rows "Ähnlich zu" and "Bilder zu" always carry their space and bounds, so their value is
    # never empty: cleared, they name no source - and are dropped on submit, so their chip has to go
    # as well.
    test 'a submitted similarity filter naming neither a content nor a term narrows nothing' do
      bounds = { 'external_system' => @space.id, 'min_distance' => '0.1', 'max_distance' => '0.3' }

      assert DataCycleCore::StoredFilter.narrows_nothing?(similarity_filter(bounds.merge('thing' => '')))
      assert DataCycleCore::StoredFilter.narrows_nothing?(similarity_filter(bounds.merge('query' => ' ')))
      assert_not DataCycleCore::StoredFilter.narrows_nothing?(similarity_filter(bounds.merge('thing' => @visible.id)))
      assert_not DataCycleCore::StoredFilter.narrows_nothing?(similarity_filter(bounds.merge('query' => 'Küche')))
      assert_not DataCycleCore::StoredFilter.narrows_nothing?(similarity_filter(REFUSED))
    end

    # The query reads `Thing` as `thing` (EmbeddingSimilarity.normalized_value), so the check does.
    test 'a request is checked under the keys the query reads' do
      assert_equal REFUSED, request_value({ 'Thing' => @hidden.id })
      assert_equal REFUSED, request_value({ 'thing' => @visible.id, 'THING' => @hidden.id })
    end

    # Type::StoredFilter::Parameters turns a filter without a type into one - after the intake, if
    # the intake did not read it the same way.
    test 'a request is checked for a similarity filter written without its type' do
      filters = request_filters({ 'similar_to' => { 'thing' => @hidden.id } }, { 'v' => 'x', 'similar_to' => { 'thing' => @hidden.id, 'limit' => '3' } })

      assert_equal ['similar_to', 'similar_to'], filters.pluck('t')
      assert_equal [REFUSED, REFUSED], filters.pluck('v')
    end

    test 'a request checks the similarity filters in a union too' do
      filters = request_filters(
        union_filter(similarity_filter({ 'thing' => @hidden.id }), fulltext_filter('Burg')),
        union_filter({ 'similar_to' => { 'thing' => @hidden.id } }),
        union_filter([similarity_filter({ 'thing' => @visible.id, 'vector' => [1.0] })])
      )

      assert_equal [similarity_filter(REFUSED), fulltext_filter('Burg')], filters.first['v']
      assert_equal [REFUSED], filters.second['v'].pluck('v')
      assert_equal [[similarity_filter({ 'thing' => @visible.id })]], filters.third['v']
    end

    # A saved search reaches a viewer past the request's checks: opened by id, or as the search of
    # "Ähnliche Bilder". The semantic sort carries the same source as the filter.
    test 'the user filters refuse the similarity filters and drop the sorts whose source the viewer may not see' do
      hidden = { 'thing' => @hidden.id, 'external_system' => @space.id }
      visible = { 'thing' => @visible.id, 'external_system' => @space.id }
      stored_filter = DataCycleCore::StoredFilter.new(
        parameters: [similarity_filter(hidden), similarity_filter(visible), union_filter(similarity_filter(hidden)), fulltext_filter('Burg')],
        sort_parameters: [{ 'm' => 'similarity_semantic', 'o' => 'ASC', 'v' => hidden }, { 'm' => 'similarity_semantic', 'o' => 'ASC', 'v' => visible }]
      )

      with_hidden_image { stored_filter.apply_user_filter(@user, { scope: 'backend' }) }

      expected = [similarity_filter(REFUSED), similarity_filter(visible), union_filter(similarity_filter(REFUSED)), fulltext_filter('Burg')]

      assert_equal(expected, stored_filter.parameters.reject { |filter| filter['c'].in?(['u', 'uf']) })
      assert_equal [visible], stored_filter.sort_parameters.pluck('v')
    end

    # A term names no content a viewer could be refused.
    test 'the user filters keep the search term of a saved search' do
      term = { 'query' => 'Küche', 'external_system' => @image_space.id, 'max_distance' => 0.61 }
      stored_filter = DataCycleCore::StoredFilter.new(parameters: [similarity_filter(term)], sort_parameters: [{ 'm' => 'similarity_semantic', 'o' => 'ASC', 'v' => term }])

      with_hidden_image { stored_filter.apply_user_filter(@user, { scope: 'backend' }) }

      assert_equal([term], stored_filter.parameters.reject { |filter| filter['c'].in?(['u', 'uf']) }.pluck('v'))
      assert_equal [term], stored_filter.sort_parameters.pluck('v')
    end

    # A saved search was never through the intake: its keys are read as the query reads them too.
    test 'the user filters read a saved similarity filter under the keys the query reads' do
      stored_filter = DataCycleCore::StoredFilter.new(parameters: [similarity_filter({ 'Thing' => @hidden.id }), similarity_filter({ ' thing' => @visible.id })])

      with_hidden_image { stored_filter.apply_user_filter(@user, { scope: 'backend' }) }

      assert_equal([REFUSED, { 'thing' => @visible.id }], stored_filter.parameters.reject { |filter| filter['c'].in?(['u', 'uf']) }.pluck('v'))
    end

    # Checked on every search with user filters; one without a similarity source must come out as
    # it went in - an empty union branch matches everything - or a saved search would lose its query
    # cache (StoredFilter#things).
    test 'the user filters leave a search without a similarity source untouched' do
      parameters = [union_filter([], nil, fulltext_filter('Burg')), union_filter.merge('v' => { '0' => fulltext_filter('Burg') }), fulltext_filter('Burg')]
      stored_filter = DataCycleCore::StoredFilter.new(parameters: parameters.deep_dup)

      stored_filter.refuse_hidden_similarity_sources!(@user)

      assert_equal parameters, stored_filter.parameters
    end

    # The object browser's and the map editor's searches come from the request as definitions.
    test 'a definition may not name a similarity filter' do
      definition = [
        similarity_filter({ 'thing' => @visible.id }),
        { 'similar_to' => { 'thing' => @visible.id } },
        union_filter(similarity_filter({ 'thing' => @visible.id }), fulltext_filter('Burg')),
        fulltext_filter('Burg')
      ]
      stored_filter = DataCycleCore::StoredFilter.new.parameters_from_hash(definition)

      assert_equal [union_filter(fulltext_filter('Burg')), fulltext_filter('Burg')], stored_filter.parameters
    end

    test 'a sort from a request does not order by similarity' do
      sorts = [{ 'm' => 'similarity_semantic', 'v' => { 'thing' => @hidden.id } }, { 'm' => 'proximity_geographic', 'v' => [13.0, 47.0] }]

      assert_equal ['proximity_geographic'], DataCycleCore::StoredFilter.without_similarity_sorts(sorts).pluck('m')
    end

    # Comparing a union with another type's filter compared its branches with that filter's values.
    test 'a union is equal to no filter of another type' do
      union = union_filter(fulltext_filter('Burg'))

      assert_not DataCycleCore::StoredFilter.new.filter_equal?(union, { 't' => 'not_content_ids', 'v' => [@hidden.id] }, consider_context: false)
    end
  end
end
