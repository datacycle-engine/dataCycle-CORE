# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # #47880: the dashboard filters of the imageFinderPixie - "Ähnlich zu" an image, which "Weitere
  # Ergebnisse" of "Ähnliche Bilder" opens, and "Bilder zu" a search term - carried like any other
  # filter, for a source the viewer may see.
  class DashboardSimilarityFilterTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    before(:all) do
      @current_user = User.find_by(email: 'admin@datacycle.at')
      @space = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'Dashboard-Similarity-Space') { |s| s.identifier = 'dashboard-similarity-space' }
      # cosine distances to the source: nearer 0.0715, farther 0.1056 - only the nearer within a term's
      # bound
      @space.update!(default_options: { 'duplicate_max_distance' => 0.05, 'similar_max_distance' => 0.5, 'query_max_distance' => 0.09 })
      @source = embedded_image('Source', [1.0, 0.0, 0.0])
      # created before the nearer one, so an answer in the order the rows were written would fail
      @farther = embedded_image('Farther', [1.0, 0.5, 0.0])
      @nearer = embedded_image('Nearer', [1.0, 0.4, 0.0])
      @previous_user_filters = DataCycleCore.user_filters.deep_dup
    end

    after(:all) do
      DataCycleCore.user_filters = @previous_user_filters
    end

    setup do
      sign_in(@current_user)
    end

    def embedded_image(label, vector)
      image = pixie_image("Dashboard Similarity #{label} #{SecureRandom.hex(4)}", with_asset: false)
      DataCycleCore::Embedding.create!(thing: image, external_system: @space, embedding: vector, dimensions: vector.size)
      image
    end

    def similarity_params(value)
      { f: { '0' => { 'c' => 'a', 'n' => 'similar_to', 't' => 'similar_to', 'v' => value } }, language: ['all'] }
    end

    # The filter "Bilder zu" as its row posts it.
    def term_params(value)
      { f: { '0' => { 'c' => 'a', 'n' => 'Similar_to_query', 't' => 'similar_to', 'q' => 'query', 'm' => 'i', 'v' => value } }, language: ['all'] }
    end

    # "Parkplatz" as the image space's model embeds it: where the source image lies.
    def with_term_vector(&)
      embed = ->(text:, external_system: nil, **) { { 'embedding' => [1.0, 0.0, 0.0], 'dimensions' => 3 } if text == 'Parkplatz' && external_system == @space }

      Feature::Embedding.stub(:embed_text, embed, &)
    end

    def listed_ids
      deferred_results.css('li.grid-item').pluck('id')
    end

    def with_image_space(&)
      Feature::Embedding.stub(:image_external_source, @space, &)
    end

    def similarity_row
      css_select('.advanced-filter[data-label=similar_to]')
    end

    def term_row
      css_select('.advanced-filter[data-label=similar_to_query]')
    end

    # @return [Hash{String => String}] the space and bounds a row carries
    def row_bounds(row = similarity_row)
      row.css('input[type=hidden][name*="[v]["]').to_h { |input| [input['name'][/\[v\]\[(\w+)\]/, 1], input['value']] }
    end

    # @return [Hash] the row's filter as the dashboard form posts it
    def submitted_row(row = similarity_row)
      fields = row.css('input[type=hidden]').to_h { |input| [input['name'], input['value']] }
      row.css('select').each { |select| fields[select['name']] = select.at_css('option[selected]')&.[]('value').to_s }
      Rack::Utils.parse_nested_query(URI.encode_www_form(fields))['f'].values.first
    end

    # The open form rebuilds a row's chip from the row as it stands, straight from the request.
    def rebuilt_chip(value, **row)
      post add_tag_group_path, params: { f: { 'similar-to-1' => { 'n' => 'similar_to', 't' => 'similar_to', 'm' => 'i', 'v' => value }.merge(row) } }

      assert_response :success
      response.parsed_body['html']
    end

    def unavailable
      I18n.t('filter.similar_to_unavailable', locale: :de)
    end

    # The viewer's backend user filters leave out the source image.
    def with_hidden_source
      DataCycleCore.user_filters = {
        tmp_dashboard_similarity: {
          'segments' => [{ 'name' => 'DataCycleCore::Abilities::Segments::UsersByRole', 'parameters' => [@current_user.role_name] }],
          'force' => true,
          'scope' => ['backend'],
          'stored_filter' => [{ 't' => 'not_content_ids', 'v' => [@source.id] }]
        }
      }
      yield
    ensure
      DataCycleCore.user_filters = @previous_user_filters
    end

    test 'the dashboard lists the images most like an image, nearest first' do
      get root_path, params: similarity_params({ 'thing' => @source.id, 'external_system' => @space.id })

      assert_response :success
      assert_select '.tag-group.similar_to', text: /#{Regexp.escape(@source.title)}/
      assert_equal [@nearer.id, @farther.id], listed_ids
    end

    # Refused, the filter stays - its chip names no image - and finds nothing, as the API answers.
    test 'the dashboard finds nothing for an image the viewer may not see' do
      with_hidden_source do
        get root_path, params: similarity_params({ 'thing' => @source.id, 'external_system' => @space.id })

        assert_response :success
        assert_select '.tag-group.similar_to', text: /#{I18n.t('filter.similar_to_unavailable', locale: :de)}/
        assert_select '.tag-group.similar_to', text: /#{Regexp.escape(@source.title)}/, count: 0
        assert_empty listed_ids
      end
    end

    test 'the dashboard finds nothing for an image the viewer may not see in a union' do
      union = { 'c' => 'a', 'n' => 'Union', 't' => 'union', 'v' => [{ 'similar_to' => { 'thing' => @source.id, 'external_system' => @space.id } }] }

      with_hidden_source do
        get root_path, params: { f: { '0' => union }, language: ['all'] }

        assert_response :success
        assert_empty listed_ids
      end
    end

    test 'the filter menu offers images like an image and images for a term' do
      get root_path

      assert_response :success
      assert_select 'select#add_advanced_filter optgroup[label=?]', I18n.t('filter_groups.similar_to', locale: :de) do
        assert_select 'option[value=similar_to]:not([data-advancedtype])', text: I18n.t('filter.similar_to', locale: :de)
        assert_select 'option[value=similar_to][data-advancedtype=query]', text: I18n.t('filter.similar_to_query', locale: :de)
      end
    end

    # A row writes its value back, bounds included: a saved search's first page and its count run on
    # the search as saved, its next pages on the rows the form posts - with the space's bounds of
    # today, a recalibrated space would page through other images than it counted.
    test 'a similarity filter is a row naming its image, which an editor can change' do
      value = { 'thing' => @source.id, 'external_system' => @space.id, 'min_distance' => '0.01', 'max_distance' => '0.9' }

      with_image_space { get root_path, params: similarity_params(value) }

      assert_response :success
      assert_select similarity_row, 'select.async-select[name$="[v][thing]"] option[selected]', count: 1 do |options|
        assert_equal @source.id, options.first['value']
      end
      assert_equal value.except('thing'), row_bounds
    end

    # Refused, the row names no image and carries the refusal: submitted again with any other filter
    # changed, it still finds nothing - an empty picker would drop the filter and list the rest.
    test 'the row of an image the viewer may not see names none and keeps finding nothing' do
      with_hidden_source do
        with_image_space { get root_path, params: similarity_params({ 'thing' => @source.id, 'external_system' => @space.id }) }
      end

      assert_response :success
      assert_select similarity_row, 'select[name$="[v][thing]"] option[selected]', count: 1, text: unavailable
      assert_select similarity_row, "option[value='#{@source.id}']", 0
      row = submitted_row

      with_image_space do
        get root_path, params: { f: { '0' => row }, language: ['all'] }

        assert_empty listed_ids
      end

      with_image_space do
        get root_path, params: { f: { '0' => row.deep_merge('v' => { 'thing' => '' }) }, language: ['all'] }

        assert_not_empty listed_ids, 'a cleared picker leaves no filter'
      end
    end

    # The picker offers images only: the bounds are the image space's.
    test 'a new similarity row picks among images, in the image space and within its bounds' do
      with_image_space { post add_filter_path, params: { t: 'similar_to', n: 'Similar_to' } }

      assert_response :success
      row = Nokogiri::HTML5.fragment(response.parsed_body['html'])
      query = JSON.parse(row.at_css('select.async-select[name$="[v][thing]"]')['data-query-params'])

      assert_equal [{ 'template_names' => Feature::ImageFinderPixie.image_template_names }], query['stored_filter']
      assert_includes query['stored_filter'].first['template_names'], @source.template_name
      assert_equal({ 'external_system' => @space.id, 'min_distance' => '0.05', 'max_distance' => '0.5' }, row_bounds(row))
    end

    test 'a rebuilt chip names the image of a row only for a viewer who may see it' do
      value = { 'thing' => @source.id, 'external_system' => @space.id }

      assert_includes rebuilt_chip(value), @source.title

      hidden = with_hidden_source { rebuilt_chip(value) }

      assert_includes hidden, unavailable
      assert_not_includes hidden, @source.title
    end

    # Cleared, the picker leaves the row its space and bounds, and the filter is dropped on submit -
    # so is its chip, rather than reading "nicht verfügbar" for a filter that no longer applies.
    test 'a row whose image is cleared has no chip' do
      assert_empty rebuilt_chip({ 'thing' => '', 'external_system' => @space.id, 'min_distance' => '0.05', 'max_distance' => '0.5' })
    end

    # Its semantic sort carries the same source; the model test checks that it goes too.
    test 'a saved search finds nothing for an image its viewer may not see' do
      value = { 'thing' => @source.id, 'external_system' => @space.id }
      stored_filter = DataCycleCore::StoredFilter.create!(
        user: DataCycleCore::User.find_by(email: 'tester@datacycle.at'),
        language: ['all'],
        parameters: similarity_params(value)[:f].values,
        sort_parameters: [{ 'm' => 'similarity_semantic', 'o' => 'ASC', 'v' => value }]
      )

      with_hidden_source do
        get root_path, params: { stored_filter: stored_filter.id }

        assert_response :success
        assert_select '.tag-group.similar_to', text: /#{Regexp.escape(@source.title)}/, count: 0
        assert_select similarity_row, 'select[name$="[v][thing]"] option[selected]', count: 1, text: unavailable
        assert_select similarity_row, "option[value='#{@source.id}']", 0
        assert_empty listed_ids
      end
    end

    # The term is compared with the pictures, not looked for in the images' texts, which none of
    # them contains - nearest first, within the image space's bound for a term.
    test 'the dashboard lists the images nearest to a term, within its bound' do
      with_image_space do
        with_term_vector do
          get root_path, params: term_params({ 'query' => 'Parkplatz', 'external_system' => @space.id, 'max_distance' => '0.09' })

          assert_response :success
          assert_select '.tag-group.similar_to_query', text: /Parkplatz/
          assert_equal [@source.id, @nearer.id], listed_ids
        end
      end
    end

    test 'a term row names its term, which an editor can change, and keeps its bound' do
      value = { 'query' => 'Parkplatz', 'external_system' => @space.id, 'max_distance' => '0.2' }

      with_image_space { with_term_vector { get root_path, params: term_params(value) } }

      assert_response :success
      assert_select term_row, 'input[type=text][name$="[v][query]"][value=Parkplatz]', 1
      assert_select term_row, 'input[type=hidden][name$="[q]"][value=query]', 1
      assert_equal value.except('query'), row_bounds(term_row)
    end

    test 'a new term row compares in the image space, within its bound for a term' do
      with_image_space { post add_filter_path, params: { t: 'similar_to', n: 'Similar_to_query', q: 'query' } }

      assert_response :success
      row = Nokogiri::HTML5.fragment(response.parsed_body['html'])

      assert row.at_css('.advanced-filter[data-label=similar_to_query] input[type=text][name$="[v][query]"]')
      assert_equal({ 'external_system' => @space.id, 'max_distance' => '0.09' }, row_bounds(row))
    end

    test 'a term row without a term has no chip' do
      assert_empty rebuilt_chip({ 'query' => ' ', 'external_system' => @space.id, 'max_distance' => '0.09' }, 'n' => 'Similar_to_query', 'q' => 'query')
      assert_includes rebuilt_chip({ 'query' => 'Parkplatz', 'external_system' => @space.id }, 'n' => 'Similar_to_query', 'q' => 'query'), 'Parkplatz'
    end

    # The dashboard counts, lists and sorts by the term: one request to the provider for all three,
    # and none for the term again (EmbeddingSimilarity::SourceResolution::QUERY_CACHE_TTL).
    test 'a term costs one provider request, however often the dashboard asks for it' do
      calls = 0
      embed = lambda { |**|
        calls += 1
        { 'embedding' => [1.0, 0.0, 0.0], 'dimensions' => 3 }
      }
      term = "Parkplatz #{SecureRandom.hex(4)}"

      Feature::Embedding.stub(:embed_text, embed) do
        with_image_space { 2.times { get root_path, params: term_params({ 'query' => term, 'external_system' => @space.id, 'max_distance' => '0.09' }) } }
      end

      assert_equal 1, calls
    end

    # A request gives one term: each would be a provider request the request waits for.
    test 'a dashboard request compares one search term with the images' do
      terms = []
      embed = lambda { |text:, **|
        terms << text
        { 'embedding' => [1.0, 0.0, 0.0], 'dimensions' => 3 }
      }
      rows = ['Parkplatz', 'Strand'].map { |term| term_params({ 'query' => "#{term} #{SecureRandom.hex(4)}", 'external_system' => @space.id })[:f]['0'] }

      Feature::Embedding.stub(:embed_text, embed) do
        with_image_space { get root_path, params: { f: { '0' => rows.first, '1' => rows.second }, language: ['all'] } }
      end

      assert_response :success
      assert_equal [rows.first.dig('v', 'query')], terms.uniq
      assert_select '.tag-group.similar_to_query', 1
    end
  end
end
