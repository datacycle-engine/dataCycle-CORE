# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # #47880: "Ähnliche Bilder", the lazily loaded block of the image finder under an image's detail
  # view.
  class ImageFinderPixieIntegrationTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    before(:all) do
      @current_user = User.find_by(email: 'admin@datacycle.at')
      @space = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'ImageFinder-Integration-Space') { |s| s.identifier = 'image-finder-integration-space' }
      # cosine distances to the source: similar 0.0715, also similar 0.1056 - both above this bound
      @space.update!(default_options: { 'duplicate_max_distance' => 0.05 })

      @source = embedded_image('Source', [1.0, 0.0, 0.0])
      @similar = embedded_image('Similar', [1.0, 0.4, 0.0], with_asset: true)
      @also_similar = embedded_image('AlsoSimilar', [1.0, 0.5, 0.0])
      @without_vector = pixie_image("ImageFinder Integration Without #{SecureRandom.hex(4)}", with_asset: false)
      @article = create_content('Artikel', { name: "ImageFinder Integration Artikel #{SecureRandom.hex(4)}" })
    end

    setup do
      sign_in(@current_user)
    end

    def embedded_image(label, vector, with_asset: false)
      image = pixie_image("ImageFinder Integration #{label} #{SecureRandom.hex(4)}", with_asset:)
      DataCycleCore::Embedding.create!(thing: image, external_system: @space, embedding: vector, dimensions: vector.size)
      image
    end

    def with_image_space(&)
      Feature::Embedding.stub(:external_source, ->(_content = nil) { @space }) do
        Feature::Embedding.stub(:image_external_source, @space, &)
      end
    end

    # How many queries one more tile adds to a request that renders as many tiles as it is given.
    #
    # Every query counts, those the query cache answers included: in this suite the cache outlives a
    # request, where in production each request starts with an empty one. Each request is measured
    # from an empty Rails.cache, so a tile an earlier one rendered does not answer from it, and after
    # a first request has warmed what the process keeps.
    #
    # @yieldparam count [Integer] the tiles to render
    # @return [Integer]
    def queries_per_tile
      yield 2
      one, two = [1, 2].map do |count|
        Rails.cache.clear
        queries = 0
        counter = ->(*, payload) { queries += 1 unless payload[:name] == 'SCHEMA' }
        ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { yield count }
        queries
      end

      two - one
    end

    # A tile of the dashboard grid: the dashboard filtered to the images within +max_distance+ of the
    # source.
    def dashboard_queries_per_tile
      queries_per_tile do |count|
        value = { 'thing' => @source.id, 'external_system' => @space.id, 'max_distance' => count == 1 ? 0.09 : 0.2 }
        get root_path, params: { f: { 'similar' => { 'c' => 'a', 'n' => 'similar_to', 't' => 'similar_to', 'v' => value } }, language: ['all'], mode: 'grid' }

        assert_select '#search-results li.grid-item', count
      end
    end

    # Turbo follows a link inside a frame even with Drive off: a tile's link would load its content
    # into the block, which that page lacks, and empty it. The frame opts its links out, so they open
    # their content as anywhere else in the backend.
    test 'the detail view of an image loads its similar images lazily' do
      get thing_path(@source)

      assert_response :success
      assert_select "turbo-frame#similar_contents_#{@source.id}[src=?][loading=lazy][data-turbo=false]", similar_contents_thing_path(@source)
    end

    test 'the detail view of anything else has no similar images' do
      get thing_path(@article)

      assert_response :success
      assert_select "turbo-frame#similar_contents_#{@article.id}", 0
    end

    test 'the frame lists the similar images under a header' do
      with_image_space { get similar_contents_thing_path(@source) }

      assert_response :success
      assert_select "turbo-frame#similar_contents_#{@source.id}" do
        assert_select 'section.image-finder-pixie h4', text: /\(2\)/
        assert_select 'li.grid-item', 2
      end
    end

    # Distances 0.0715 and 0.1056, i.e. cosine similarities of 92.8 and 89.4 percent - at the bottom
    # of each tile and named after its mechanism, as under a duplicate.
    test 'a system admin sees the score of each similar image' do
      sign_in(User.find_by(email: 'system_admin@datacycle.at'))

      with_image_space { get similar_contents_thing_path(@source) }

      assert_response :success
      assert_select 'li.grid-item .inner > .similarity-score:last-child', 2
      assert_select 'li.grid-item .inner > .image-thumbnail ~ .similarity-score', 1
      assert_select '.similarity-score b', text: '93'
      assert_select '.similarity-score b', text: '89'
      assert_select '.similarity-score b[data-dc-tooltip*="Embedding"]', 2
    end

    # The score of an unrelated picture still reads about 60 in gemini-embedding-2's image space,
    # more than it means to an editor.
    test 'anyone else sees the similar images without their score' do
      with_image_space { get similar_contents_thing_path(@source) }

      assert_response :success
      assert_select 'li.grid-item', 2
      assert_select '.similarity-score', 0
    end

    # The header counts what "Weitere Ergebnisse" lists, on the dashboard.
    test 'the frame counts every similar image and links the rest to the dashboard' do
      Feature::ImageFinderPixie.stub(:similar_count, 1) do
        with_image_space { get similar_contents_thing_path(@source) }
      end

      assert_response :success
      assert_select 'section.image-finder-pixie h4', text: /\(2\)/
      assert_select 'li.grid-item', 1
      assert_select 'li.pagination-container a', text: I18n.t('pagination.next', locale: :de) do |links|
        assert_match(/similar_to/, CGI.unescape(links.first['href']))
      end
    end

    # What the header counted is what the dashboard lists, in the block's order.
    test 'the further results are every similar image, nearest first' do
      href = Feature::ImageFinderPixie.stub(:similar_count, 1) do
        with_image_space { get similar_contents_thing_path(@source) }
        css_select('li.pagination-container a').first['href']
      end

      get href

      assert_response :success
      assert_equal [@similar.id, @also_similar.id], css_select('#search-results li.grid-item').pluck('id')
    end

    # The tiles load as the dashboard's grid loads its own (FilterConcern#set_grid_variables): what a
    # tile reads - translations, concepts, the viewer's watch lists - in one query for all of them.
    # Each tile asking on its own, "Ähnliche Bilder" paid 9 queries per tile where the grid pays 4.
    test 'a similar image costs its tile no more queries than a tile of the dashboard grid' do
      similar = queries_per_tile do |count|
        Feature::ImageFinderPixie.stub(:similar_count, count) { with_image_space { get similar_contents_thing_path(@source) } }

        assert_select 'li.grid-item', count
      end

      assert_operator similar, :<=, dashboard_queries_per_tile
    end

    test 'a frame showing every similar image links to no further results' do
      with_image_space { get similar_contents_thing_path(@source) }

      assert_response :success
      assert_select 'li.grid-item', 2
      assert_select 'li.pagination-container', 0
    end

    # An empty section would read as a fault; the frame answers with nothing instead.
    test 'an image without similar images gets an empty frame' do
      with_image_space { get similar_contents_thing_path(@without_vector) }

      assert_response :success
      assert_select "turbo-frame#similar_contents_#{@without_vector.id}"
      assert_select 'section.image-finder-pixie', 0
    end

    test 'the frame refuses a content that is not an image' do
      with_image_space { get similar_contents_thing_path(@article), headers: { 'ACCEPT' => 'application/json' } }

      assert_response :unauthorized
    end

    # The Suchbegriff stays the fulltext search it is without the imageFinderPixie: its term goes
    # to no provider.
    test 'a dashboard search by term asks no provider' do
      Feature::Embedding.stub(:embed_text, ->(**) { flunk 'the search term went to a provider' }) do
        with_image_space { post root_path, params: { f: { '0' => { 'c' => 'a', 'n' => 'Suchbegriff', 't' => 'fulltext_search', 'v' => 'wolkenloser Himmel' } } } }
      end

      assert_response :success
    end
  end
end
