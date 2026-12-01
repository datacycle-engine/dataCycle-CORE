# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # The filters of Filter::Common::DuplicateCandidate against pairs written straight into
  # thing_duplicates, so that each test names the shape of pair it covers.
  class DuplicateCandidateSearchTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @contents = ['Original', 'Duplicate', 'Title twin', 'Name twin', 'Unpaired'].map { |name| create_content('Artikel', { name: }) }
      @original, @duplicate, @title_twin, @name_twin, @unpaired = @contents
    end

    def create_pair(original, duplicate, method: 'only_title', score: 100, false_positive: false)
      DataCycleCore::ThingDuplicate.create!(thing_id: original.id, thing_duplicate_id: duplicate.id, method:, score:, false_positive:)
    end

    def search
      DataCycleCore::Filter::Search.new(locale: :de)
    end

    # the names of this class's contents that +filter+ returns, in the order they were created
    def names(filter)
      ids = filter.pluck(:id)
      @contents.select { |content| ids.include?(content.id) }.map(&:name)
    end

    # every node of the plan Postgres makes for +filter+, the root first
    def plan_nodes(filter)
      flatten_plan(JSON.parse(ActiveRecord::Base.connection.select_value("EXPLAIN (FORMAT JSON) #{filter.query.to_sql}")).first['Plan'])
    end

    def flatten_plan(node)
      [node, *Array.wrap(node['Plans']).flat_map { |child| flatten_plan(child) }]
    end

    test 'the exclusion leaves out both contents of a pair, the one stored as thing_duplicate_id as well' do
      create_pair(@original, @duplicate)

      assert_equal ['Original', 'Duplicate'], names(search.duplicate_candidates('true'))
      assert_equal ['Title twin', 'Name twin', 'Unpaired'], names(search.duplicate_candidates('false'))
    end

    test 'a pair marked false positive excludes neither content' do
      create_pair(@original, @duplicate, false_positive: true)

      assert_empty names(search.duplicate_candidates('true'))
      assert_equal @contents.map(&:name), names(search.duplicate_candidates('false'))
    end

    test 'not_duplicate_candidate_filter excludes only the pairs of the method and score range it names' do
      create_pair(@original, @duplicate, method: 'only_title', score: 100)
      create_pair(@title_twin, @name_twin, method: 'name_similarity', score: 80)

      assert_equal ['Title twin', 'Name twin', 'Unpaired'], names(search.not_duplicate_candidate_filter({ 'method' => 'only_title' }))
      assert_equal ['Unpaired'], names(search.not_duplicate_candidate_filter({ 'method' => 'all' }))
      assert_equal ['Title twin', 'Name twin', 'Unpaired'], names(search.not_duplicate_candidate_filter({ 'min' => '80.5' }))
      assert_equal ['Original', 'Duplicate', 'Unpaired'], names(search.not_duplicate_candidate_filter({ 'max' => '80' }))
    end

    # The detail view, Thing#duplicate_candidates and the duplicates endpoint of API v4 read the
    # duplicate_candidates view; the filters have to name the same contents.
    test 'the filters return exactly the contents for which the duplicate_candidates view lists a candidate' do
      create_pair(@original, @duplicate, method: 'only_title', score: 100)
      create_pair(@title_twin, @duplicate, method: 'name_similarity', score: 80)
      create_pair(@name_twin, @unpaired, false_positive: true)

      with_candidates = @contents.select { |content| content.duplicate_candidates.exists? }.map(&:name)
      with_title_candidates = @contents.select { |content| content.duplicate_candidates.exists?(duplicate_method: 'only_title') }.map(&:name)

      assert_equal ['Original', 'Duplicate', 'Title twin'], with_candidates
      assert_equal with_candidates, names(search.duplicate_candidates('true'))
      assert_equal @contents.map(&:name) - with_candidates, names(search.duplicate_candidates('false'))
      assert_equal with_title_candidates, names(search.duplicate_candidate_filter({ 'method' => 'only_title' }))
      assert_equal @contents.map(&:name) - with_title_candidates, names(search.not_duplicate_candidate_filter({ 'method' => 'only_title' }))
    end

    # Canonical anchor for the plan shape the doc blocks of Filter::Common::DuplicateCandidate's
    # with_candidate_among and without_candidate_among argue for. The forms they rule out return the
    # same contents, only slower, so only these two tests would notice them.
    test 'the exclusion plans as two anti joins on thing_duplicates' do
      anti_joins = plan_nodes(search.duplicate_candidates('false')).select { |node| node['Join Type'].to_s.end_with?('Anti') }

      assert_equal 2, anti_joins.size
      assert(anti_joins.all? { |join| flatten_plan(join).any? { |node| node['Relation Name'] == 'thing_duplicates' } })
    end

    test 'the positive form plans as a join, not as a subplan run for each content' do
      assert(plan_nodes(search.duplicate_candidates('true')).none? { |node| node['Parent Relationship'] == 'SubPlan' })
    end
  end
end
