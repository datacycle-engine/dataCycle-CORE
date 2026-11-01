# frozen_string_literal: true

require 'v4/base'

module DataCycleCore
  module Api
    module V4
      module Sort
        # #49844: sort=similarity.semantic - ordering by distance in an embedding vector space.
        class SimilaritySemanticTest < DataCycleCore::V4::Base
          before(:all) do
            @embedding_before_state = DataCycleCore.features[:embedding].deep_dup
            DataCycleCore.features[:embedding][:enabled] = true
            DataCycleCore::Feature::Embedding.reload

            @system = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'SemanticSort-Test-System') { |s| s.identifier = 'semantic-sort-test-system' }

            @source = embedded_content('Source', [1.0, 0.0, 0.0])
            @near = embedded_content('Near', [0.9, 0.1, 0.0])
            @far = embedded_content('Far', [0.0, 1.0, 0.0])
            # created last, so the default order (newest first: mid, far, near) matches neither
            # direction of the semantic sort
            @mid = embedded_content('Mid', [0.5, 0.5, 0.0])
          end

          after(:all) do
            DataCycleCore.features = DataCycleCore.features.except(:embedding)
              .merge({ embedding: @embedding_before_state })
            DataCycleCore::Feature::Embedding.reload
          end

          def embedded_content(label, vector)
            content = create_content('Artikel', { name: "SemanticSort #{label} #{SecureRandom.hex(6)}" })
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

          test 'sort=similarity.semantic takes its source from the similarTo filter' do
            assert_equal [@near.id, @mid.id, @far.id], graph_ids(filter: { similarTo: { thing: @source.id } }, sort: 'similarity.semantic')
          end

          test 'sort=-similarity.semantic puts the most distant first' do
            assert_equal [@far.id, @mid.id, @near.id], graph_ids(filter: { similarTo: { thing: @source.id } }, sort: '-similarity.semantic')
          end

          # Without the implicit sort the result would carry the default ordering (boost,
          # updated_at, id) and "nearest first" would depend on insertion order.
          test 'a similarTo filter orders by distance without an explicit sort' do
            assert_equal [@near.id, @mid.id, @far.id], graph_ids(filter: { similarTo: { thing: @source.id } })
            assert_equal [@near.id, @mid.id, @far.id], graph_ids(filter: { similarTo: { thing: @source.id } }, sort: 'similarity.semantic')
          end

          # sort_similarity is aliased to the fulltext relevance sort; the two keys must not be
          # confused for one another.
          test 'sort=similarity still means fulltext relevance' do
            post api_v4_things_path(filter: { search: 'SemanticSort Far' }, sort: 'similarity')

            assert_response :ok
            assert_equal @far.id, response.parsed_body['@graph'].first['@id']
          end

          # Without the feature the similarTo filter is a no-op, and the fulltext relevance keeps
          # ordering: no semantic sort is injected in its place. The source lies 1.0 from the far
          # content, beyond maxDistance, so it is listed only if the filter really does nothing.
          test 'a similarTo filter of a disabled feature leaves the fulltext relevance in charge' do
            DataCycleCore.features[:embedding][:enabled] = false
            DataCycleCore::Feature::Embedding.reload

            ids = graph_ids(filter: { search: 'SemanticSort Source', similarTo: { thing: @far.id, maxDistance: 0.5 } })

            assert_equal @source.id, ids.first
          ensure
            DataCycleCore.features[:embedding][:enabled] = true
            DataCycleCore::Feature::Embedding.reload
          end

          test 'sort=similarity.semantic without a similarTo filter is inert' do
            ids = graph_ids(sort: 'similarity.semantic')

            assert_equal DataCycleCore::Thing.where.not(content_type: 'embedded').count, ids.size
          end
        end
      end
    end
  end
end
