# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Feature
    # #47880: the image finder - similar images under an image and the dashboard filter "Ähnlich zu" -
    # read from the image space of the embedding feature.
    class ImageFinderPixieTest < DataCycleCore::TestCases::ActiveSupportTestCase
      before(:all) do
        @space = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'ImageFinder-Test-Space') { |s| s.identifier = 'image-finder-test-space' }
        @space.update!(default_options: { 'duplicate_max_distance' => 0.05, 'similar_max_distance' => 0.5 })
        @user = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
        @previous_user_filters = DataCycleCore.user_filters.deep_dup

        # cosine distances to the source: duplicate 0.00005, nearer 0.0715, near 0.1056, far 1.0
        @source = embedded_image('Source', [1.0, 0.0, 0.0])
        @duplicate = embedded_image('Duplicate', [1.0, 0.01, 0.0])
        @nearer = embedded_image('Nearer', [1.0, 0.4, 0.0])
        @near = embedded_image('Near', [1.0, 0.5, 0.0])
        @far = embedded_image('Far', [0.0, 1.0, 0.0])
        @without_vector = pixie_image("ImageFinder Without #{SecureRandom.hex(4)}", with_asset: false)
        @article = create_content('Artikel', { name: "ImageFinder Artikel #{SecureRandom.hex(4)}" })
      end

      after(:all) do
        DataCycleCore.user_filters = @previous_user_filters
      end

      def embedded_image(label, vector)
        image = pixie_image("ImageFinder #{label} #{SecureRandom.hex(4)}", with_asset: false)
        DataCycleCore::Embedding.create!(thing: image, external_system: @space, embedding: vector, dimensions: vector.size)
        image
      end

      def feature
        DataCycleCore::Feature::ImageFinderPixie
      end

      # The image space the embedding feature configures, which the stand-in does not.
      def with_image_space(&)
        Feature::Embedding.stub(:external_source, ->(_content = nil) { @space }) do
          Feature::Embedding.stub(:image_external_source, @space, &)
        end
      end

      test 'only images take part' do
        assert feature.allowed?(@source)
        assert_not feature.allowed?(@article)
      end

      # Duplicates are the duplicate check's business, and what lies past the space's similarity
      # bound is no longer similar.
      test 'similar images are the nearest ones between the duplicate and the similarity bound' do
        ids = with_image_space { feature.similar_images(@source, @user).map(&:id) }

        assert_equal [@nearer.id, @near.id], ids
      end

      test 'similar images are as many as configured' do
        ids = feature.stub(:similar_count, 1) do
          with_image_space { feature.similar_images(@source, @user).map(&:id) }
        end

        assert_equal [@nearer.id], ids
      end

      test 'the distances of similar images are their distances to the image they are listed under' do
        distances = with_image_space { feature.distances_to(@source, [@nearer, @near]) }

        assert_equal [@nearer.id, @near.id].sort, distances.keys.sort
        assert_in_delta 0.0715, distances[@nearer.id], 0.0001
        assert_in_delta 0.1056, distances[@near.id], 0.0001
      end

      # The header counts what "Weitere Ergebnisse" lists, not the tiles above it.
      test 'the similar images found are counted beyond those shown' do
        total = feature.stub(:similar_count, 1) do
          with_image_space { feature.similar_images_total(@source, @user) }
        end

        assert_equal 2, total
      end

      # The dashboard's "Ähnlich zu" filter carries them too, so it lists what "Weitere Ergebnisse"
      # lists.
      test 'similarity is bounded as the image space bounds it' do
        assert_equal({ 'external_system' => @space.id, 'min_distance' => 0.05, 'max_distance' => 0.5 }, with_image_space { feature.similar_to_bounds })
        assert_nil feature.similar_to_bounds(nil)
      end

      # A term lies further from every image than an image from a similar one, so the dashboard
      # filter "Bilder zu" has a bound of its own, and none for duplicates.
      test 'images for a term are bounded as the image space bounds a term' do
        bounds = DataCycleCore::EmbeddingSimilarity.stub(:query_max_distance, 0.6) { with_image_space { feature.query_bounds } }

        assert_equal({ 'external_system' => @space.id, 'max_distance' => 0.6 }, bounds)
        assert_equal({ 'external_system' => @space.id }, with_image_space { feature.query_bounds })
        assert_nil feature.query_bounds(nil)
      end

      test 'image templates are those whose asset is an image' do
        names = feature.image_template_names

        assert_includes names, @source.template_name
        assert_not_includes names, @article.template_name
      end

      test 'all similar images are a dashboard search for the same similarity' do
        params = with_image_space { feature.similar_images_dashboard_params(@source) }
        filter = params[:f].values.sole

        assert_equal 'similar_to', filter['t']
        assert_equal({ 'thing' => @source.id, 'external_system' => @space.id, 'min_distance' => 0.05, 'max_distance' => 0.5 }, filter['v'])
        assert_equal ['all'], params[:language]
      end

      # Asked of the dashboard's rule (StoredFilterExtensions::SimilaritySources): outside the
      # viewer's user filters, the image's similarity would be dropped and everything listed.
      test 'an image outside the viewer\'s user filters has no similar images' do
        DataCycleCore.user_filters = {
          tmp_image_finder_source: {
            'segments' => [{ 'name' => 'DataCycleCore::Abilities::Segments::UsersByRole', 'parameters' => [@user.role_name] }],
            'force' => true,
            'scope' => ['backend'],
            'stored_filter' => [{ 't' => 'not_content_ids', 'v' => [@source.id] }]
          }
        }

        assert_empty(with_image_space { feature.similar_images(@source, @user) })
        assert_equal(0, with_image_space { feature.similar_images_total(@source, @user) })
      ensure
        DataCycleCore.user_filters = @previous_user_filters
      end

      test 'an image without a vector has no similar images' do
        assert_empty(with_image_space { feature.similar_images(@without_vector, @user) })
      end

      # The visibility rules of a person live in their backend user filters; a bare query would
      # show what they may not see.
      test 'similar images leave out what the viewer may not see' do
        DataCycleCore.user_filters = {
          tmp_image_finder_scope: {
            'segments' => [{ 'name' => 'DataCycleCore::Abilities::Segments::UsersByRole', 'parameters' => [@user.role_name] }],
            'force' => true,
            'scope' => ['backend'],
            'stored_filter' => [{ 't' => 'not_content_ids', 'v' => [@nearer.id] }]
          }
        }

        assert_equal([@near.id], with_image_space { feature.similar_images(@source, @user).map(&:id) })
      ensure
        DataCycleCore.user_filters = @previous_user_filters
      end
    end
  end
end
