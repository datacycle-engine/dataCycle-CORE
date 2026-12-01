# frozen_string_literal: true

require 'test_helper'
require DataCycleCore::Engine.root.join('db', 'data_migrate', '20261021111753_rename_bild_embedding_duplicate_method')

module DataCycleCore
  # #47886: the embedding duplicate rule of datacycle-feature-embedding is no longer images only.
  class RenameBildEmbeddingDuplicateMethodMigrationTest < DataCycleCore::TestCases::ActiveSupportTestCase
    setup do
      @images = Array.new(3) { create_content('Artikel', { name: "Rename #{SecureRandom.hex(4)}" }) }
      @user = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
    end

    def pair(a, b, method:, false_positive: false, score: 97)
      DataCycleCore::ThingDuplicate.create!(thing_id: a.id, thing_duplicate_id: b.id, method:, score:, false_positive:)
    end

    # @return [String] the body of the stored filter's SQL function, StoredFilter#sync_sql_representation!
    def sql_representation(filter)
      ActiveRecord::Base.connection.select_value(ActiveRecord::Base.sanitize_sql_array(['SELECT prosrc FROM pg_proc WHERE proname = ?', filter.sql_representation_name]))
    end

    def stored_filter(method)
      DataCycleCore::StoredFilter.create!(
        name: "Rename #{SecureRandom.hex(4)}", user: @user, language: ['de'],
        parameters: [{ 't' => 'duplicate_candidate_filter', 'v' => { 'method' => method, 'min' => '90' }, 'n' => 'duplicate_candidate_filter' }]
      )
    end

    test 'pairs and stored filters of the old method move to the new one, false alarms included' do
      first, second, third = @images
      kept_apart = pair(first, second, method: 'bild_embedding', false_positive: true)
      other_rule = pair(first, third, method: 'only_title')
      old_filter = stored_filter('bild_embedding')
      other_filter = stored_filter('only_title')

      RenameBildEmbeddingDuplicateMethod.new.up

      assert_equal ['embedding_distance', true], kept_apart.reload.values_at(:method, :false_positive)
      assert_equal 'only_title', other_rule.reload.method
      assert_equal 'embedding_distance', old_filter.reload.parameters.first.dig('v', 'method')
      assert_equal '90', old_filter.parameters.first.dig('v', 'min')
      assert_equal 'only_title', other_filter.reload.parameters.first.dig('v', 'method')
    end

    # BildEmbedding scored the same picture 100, which dc:duplicates:merge_duplicates[100,...] merges
    # unattended; under its new name no pair of the rule reaches 100.
    test 'a renamed pair scores at most 99' do
      first, second, third = @images
      identical = pair(first, second, method: 'bild_embedding', score: 100)
      close = pair(first, third, method: 'bild_embedding', score: 98)

      RenameBildEmbeddingDuplicateMethod.new.up

      assert_equal [99, 98], [identical.reload.score, close.reload.score]
    end

    # A search for the same picture asked BildEmbedding for 100, which no pair of the renamed rule
    # reaches: the search finds nothing from now on, and the migration says which one it is.
    test 'a stored filter asking the old method for a score no pair reaches any more is named' do
      unreachable = DataCycleCore::StoredFilter.create!(
        name: "Rename #{SecureRandom.hex(4)}", user: @user, language: ['de'],
        parameters: [{ 't' => 'duplicate_candidate_filter', 'v' => { 'method' => 'bild_embedding', 'min' => '100' }, 'n' => 'duplicate_candidate_filter' }]
      )
      reachable = stored_filter('bild_embedding')
      verbose = ActiveRecord::Migration.verbose
      ActiveRecord::Migration.verbose = true

      output, = capture_io { RenameBildEmbeddingDuplicateMethod.new.up }

      assert_includes output, unreachable.id
      assert_not_includes output, reachable.id
    ensure
      ActiveRecord::Migration.verbose = verbose
    end

    # The dashboard's duplicate filter is a multi-select, so a search saved from it lists the method.
    test 'a stored filter listing the method moves to the new name' do
      filter = DataCycleCore::StoredFilter.create!(
        name: "Rename #{SecureRandom.hex(4)}", user: @user, language: ['de'],
        parameters: [{ 't' => 'duplicate_candidate_filter', 'v' => { 'method' => ['bild_embedding', 'only_title'] }, 'n' => 'duplicate_candidate_filter' }]
      )

      RenameBildEmbeddingDuplicateMethod.new.up

      assert_equal ['embedding_distance', 'only_title'], filter.reload.parameters.first.dig('v', 'method')
    end

    # A named stored filter is also a SQL function with the method spelled into its body
    # (resolve_stored_search, the stored_filter_<id>() functions), which a parameters update alone
    # leaves selecting the old name.
    test 'the SQL representation of a named stored filter selects the new name' do
      filter = stored_filter('bild_embedding')

      assert_includes sql_representation(filter), "'bild_embedding'"

      RenameBildEmbeddingDuplicateMethod.new.up

      assert_includes sql_representation(filter), "'embedding_distance'"
      assert_not_includes sql_representation(filter), "'bild_embedding'"
    end

    # A check that ran on the new code before the migration may have written the pair again.
    test 'a pair found under both names keeps one row' do
      first, second = @images
      pair(first, second, method: 'bild_embedding', false_positive: true)
      pair(first, second, method: 'embedding_distance')

      RenameBildEmbeddingDuplicateMethod.new.up

      rows = DataCycleCore::ThingDuplicate.where(thing_id: first.id, thing_duplicate_id: second.id)

      assert_equal ['embedding_distance'], rows.pluck(:method)
      assert rows.first.false_positive, 'the editor dismissed this pair once, under the old name'
    end
  end
end
