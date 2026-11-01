# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # #49844: a content's vector is versioned with the content - the history trigger copies its
  # embeddings rows into embedding_histories, and restoring a deleted content writes them back.
  class EmbeddingHistoryTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @system = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'Embedding-History-System') { |s| s.identifier = 'embedding-history-system' }
    end

    test 'deleting and restoring a content keeps its vector' do
      content = create_content('Artikel', { name: "Embedding History #{SecureRandom.hex(6)}" })
      DataCycleCore::Embedding.create!(thing: content, external_system: @system, embedding: [0.6, 0.8, 0.0], dimensions: 3, data: { 'embedding_source' => { 'model' => 'test' } })
      thing_id = content.id

      content.destroy_content
      history = DataCycleCore::Thing::History.where(thing_id:).where.not(deleted_at: nil).first
      kept = history.embedding_histories.find_by(external_system: @system)

      assert_equal [0.6, 0.8, 0.0], rounded(kept.embedding)

      history.restore
      restored = DataCycleCore::Embedding.find_by(thing_id:, external_system: @system)

      assert_equal [0.6, 0.8, 0.0], rounded(restored.embedding)
      assert_equal 3, restored.dimensions
      assert_equal 'test', restored.data.dig('embedding_source', 'model')
    end

    private

    # pgvector stores single precision, so 0.6 reads back as 0.6000000238418579
    def rounded(vector)
      vector.to_a.map { |v| v.round(6) }
    end
  end
end
