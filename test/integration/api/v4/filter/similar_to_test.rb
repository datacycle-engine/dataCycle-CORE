# frozen_string_literal: true

require 'v4/base'

module DataCycleCore
  module Api
    module V4
      module Filter
        # #49844: filter[similarTo] - the semantic similarity filter on the v4 content endpoint.
        class SimilarToTest < DataCycleCore::V4::Base
          before(:all) do
            @embedding_before_state = DataCycleCore.features[:embedding].deep_dup
            DataCycleCore.features[:embedding][:enabled] = true
            DataCycleCore::Feature::Embedding.reload

            @system = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'SimilarTo-Test-System') { |s| s.identifier = 'similar-to-test-system' }
            @user = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
            @previous_user_filters = DataCycleCore.user_filters.deep_dup

            @source = embedded_content('Source', [1.0, 0.0, 0.0])
            @near = embedded_content('Near', [0.9, 0.1, 0.0])
            @far = embedded_content('Far', [0.0, 1.0, 0.0])
            @without = create_content('Artikel', { name: "SimilarTo Without #{SecureRandom.hex(6)}" })
          end

          after(:all) do
            DataCycleCore.features = DataCycleCore.features.except(:embedding)
              .merge({ embedding: @embedding_before_state })
            DataCycleCore::Feature::Embedding.reload
            DataCycleCore.user_filters = @previous_user_filters
          end

          def embedded_content(label, vector)
            content = create_content('Artikel', { name: "SimilarTo #{label} #{SecureRandom.hex(6)}" })
            DataCycleCore::Embedding.create!(thing: content, external_system: @system, embedding: vector, dimensions: vector.size)
            content
          end

          # The space a source content is compared in is the one the embedding feature configures
          # for it; the stand-in configures none, so the test's system stands in for it.
          def graph_ids(params)
            DataCycleCore::Feature::Embedding.stub(:external_source, ->(_content = nil) { @system }) do
              post api_v4_things_path(params)
            end

            assert_response :ok
            response.parsed_body['@graph'].pluck('@id')
          end

          test 'filter[similarTo][thing] returns the neighbours, nearest first, without the source' do
            ids = graph_ids(filter: { similarTo: { thing: @source.id } })

            assert_equal [@near.id, @far.id], ids
          end

          test 'filter[similarTo][thing] hides contents without an embedding' do
            assert_not_includes graph_ids(filter: { similarTo: { thing: @source.id } }), @without.id
          end

          test 'filter[similarTo][maxDistance] narrows the neighbourhood' do
            ids = graph_ids(filter: { similarTo: { thing: @source.id, maxDistance: 0.1 } })

            assert_equal [@near.id], ids
          end

          test 'filter[similarTo][query] embeds the term once and answers the repeat from the cache' do
            calls = 0
            embed = lambda { |text:, **| # rubocop:disable Lint/UnusedBlockArgument
              calls += 1
              { 'embedding' => [1.0, 0.0, 0.0], 'dimensions' => 3 }
            }

            Rails.cache.clear
            DataCycleCore::Feature::Embedding.stub(:embed_text, embed) do
              assert_equal [@source.id, @near.id, @far.id], graph_ids(filter: { similarTo: { query: 'Burg mit Aussicht', externalSystem: @system.identifier } })
              assert_equal [@source.id, @near.id, @far.id], graph_ids(filter: { similarTo: { query: 'Burg mit Aussicht', externalSystem: @system.identifier } })
            end

            assert_equal 1, calls
          end

          # StoredFilter#apply_single_filter! dispatches filter['t'] onto any filter method of the
          # query with no contract in between, so the freetext variant is reachable by any signed-in
          # caller. A disabled feature must therefore cost nothing, not merely return nothing.
          test 'filter[similarTo][query] asks no provider while the feature is disabled' do
            DataCycleCore.features[:embedding][:enabled] = false
            DataCycleCore::Feature::Embedding.reload
            calls = 0
            embed = lambda { |text:, **| # rubocop:disable Lint/UnusedBlockArgument
              calls += 1
              { 'embedding' => [1.0, 0.0, 0.0], 'dimensions' => 3 }
            }

            Rails.cache.clear
            DataCycleCore::Feature::Embedding.stub(:embed_text, embed) do
              post api_v4_things_path(filter: { similarTo: { query: 'Burg mit Aussicht', externalSystem: @system.identifier } })

              assert_response :ok
            end

            assert_equal 0, calls
          ensure
            DataCycleCore.features[:embedding][:enabled] = true
            DataCycleCore::Feature::Embedding.reload
          end

          # SECURITY: ordering the caller's visible set by the distance to a content they may not
          # see reads that content's vector back - bisecting maxDistance measures its distance to
          # each visible anchor, and an empty answer already reveals whether the uuid exists.
          test 'filter[similarTo][thing] refuses a source outside the caller api scope' do
            DataCycleCore.user_filters = {
              tmp_similar_to_scope: {
                'segments' => [{ 'name' => 'DataCycleCore::Abilities::Segments::UsersByRole', 'parameters' => [@user.role_name] }],
                'force' => true,
                'scope' => ['api'],
                'stored_filter' => [{ 't' => 'not_content_ids', 'v' => [@source.id] }]
              }
            }

            assert_empty graph_ids(filter: { similarTo: { thing: @source.id } })
            assert_equal [@far.id], graph_ids(filter: { similarTo: { thing: @near.id } }), 'a visible source still works under the same scope'
          ensure
            DataCycleCore.user_filters = @previous_user_filters
          end

          # Visibility is the caller's api scope, not the request language: a cross-lingual model
          # answers "German contents like this English one".
          test 'filter[similarTo][thing] accepts a visible source without a translation in the request language' do
            english = I18n.with_locale(:en) { create_content('Artikel', { name: "SimilarTo English #{SecureRandom.hex(6)}" }) }
            DataCycleCore::Embedding.create!(thing: english, external_system: @system, embedding: [1.0, 0.0, 0.0], dimensions: 3)

            assert_includes graph_ids(filter: { similarTo: { thing: english.id } }), @source.id
          end

          # The source is normally NOT in the narrowed set - "contents like X, but only in
          # category Y" - so the check must not be made against the query being built.
          test 'filter[similarTo] combines with a filter that excludes the source itself' do
            assert_equal [@far.id], graph_ids(filter: { similarTo: { thing: @source.id }, contentId: { in: [@far.id] } })
          end

          test 'filter[similarTo] rejects an unknown key' do
            post api_v4_things_path(filter: { similarTo: { thing: @source.id, nonsense: 'x' } })

            assert_response :bad_request
          end

          test 'filter[similarTo][thing] rejects a value that is not a uuid' do
            post api_v4_things_path(filter: { similarTo: { thing: 'not-a-uuid' } })

            assert_response :bad_request
          end
        end
      end
    end
  end
end
