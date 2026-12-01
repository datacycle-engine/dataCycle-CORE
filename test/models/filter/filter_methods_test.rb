# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # The methods a filter parameter may run (Filter::FilterMethods, #53706). A value that would run
  # as Ruby raises a RuntimeError of its own, so a test that sees UnknownFilterMethodError knows the
  # method was refused before anything ran.
  class FilterMethodsTest < DataCycleCore::TestCases::ActiveSupportTestCase
    RUBY = "raise 'ran as ruby'"

    test 'the methods of the filter modules are filter methods, their prefixed forms and a host extension included' do
      ['concept_ids', 'not_content_ids', 'like_id', 'exists_graph_filter', 'not_exists_related_to', 'template_names',
       'relation_filter', 'boolean', 'in_schedule', 'equals_advanced_attributes', :fulltext_search].each do |name|
        assert DataCycleCore::Filter::Search.filter_method?(name), "#{name} is a filter method"
      end

      host_search = Class.new(DataCycleCore::Filter::Search) { prepend(Module.new { def mandatory_license(_value) = self }) }

      assert host_search.filter_method?('mandatory_license')
    end

    test 'nothing else is' do
      ['where', 'not', 'order', 'limit', 'offset', 'none', 'select', 'pluck', 'instance_eval', 'instance_exec', 'send',
       'public_send', 'sort_default', 'reset_sort', 'text_to_tsquery', 'typeahead', 'content_includes', 'union_filter',
       'filter_ids_query', 'arel_date_from_filter_object', 'exclude_thing_ids', 'apply_named_filter', 'no_such_filter',
       'advanced_numeric', 'indexed_numeric', 'indexed_value', 'candidate_pairs', 'with_candidate_among',
       'without_candidate_among', '', nil].each do |name|
        assert_not DataCycleCore::Filter::Search.filter_method?(name), "#{name.inspect} is no filter method"
      end
    end

    test 'a stored filter that names no filter method fails rather than matching every content' do
      [
        { 't' => 'instance_eval', 'v' => RUBY },
        { 't' => 'where', 'v' => '1=1' },
        { 't' => 'no_such_filter', 'v' => 'x' },
        { 't' => 'content_ids', 'm' => 'g', 'v' => ['x'] },
        { 't' => 'union', 'v' => [[{ 't' => 'where', 'v' => '1=1' }]] },
        { 't' => 'boolean', 'n' => 'instance_eval', 'v' => RUBY },
        { 't' => 'user', 'q' => 'instance_eval', 'v' => RUBY },
        { 't' => 'user', 'm' => 'e', 'q' => 'eval', 'v' => RUBY },
        { 't' => 'geo_filter', 'q' => 'instance_eval', 'v' => RUBY }
      ].each do |filter|
        assert_raises(DataCycleCore::Error::Filter::UnknownFilterMethodError, filter.inspect) do
          DataCycleCore::StoredFilter.new(parameters: [filter]).apply
        end
      end
    end

    # similar_to is server-only: a request names it in `t` only through StoredFilterExtensions::SimilaritySources,
    # which drops `limit` and `vector` and refuses a source the caller may not see
    test 'a filter that names similar_to in q or n fails before any similarity is built' do
      value = { 'thing' => SecureRandom.uuid, 'limit' => '100000', 'vector' => '[1,2,3]' }
      built = []

      DataCycleCore::EmbeddingSimilarity.stub(:build, lambda { |v|
        built << v
        nil
      }) do
        [
          { 't' => 'boolean', 'n' => 'similar_to', 'v' => value },
          { 't' => 'user', 'q' => 'similar_to', 'v' => value },
          { 't' => 'geo_filter', 'q' => 'similar_to', 'v' => value }
        ].each do |filter|
          assert_raises(DataCycleCore::Error::Filter::UnknownFilterMethodError, filter.inspect) do
            DataCycleCore::StoredFilter.new(parameters: [filter]).apply
          end
        end
      end

      assert_empty built
    end

    test 'a filter that names another one in q or n still runs it' do
      user_id = DataCycleCore::User.find_by(email: 'admin@datacycle.at').id

      sql = DataCycleCore::StoredFilter.new(parameters: [
                                              { 't' => 'boolean', 'n' => 'with_geom', 'v' => 'true' },
                                              { 't' => 'user', 'q' => 'creator', 'v' => [user_id] },
                                              { 't' => 'geo_filter', 'q' => 'geo_type', 'v' => ['point'] }
                                            ]).apply.to_sql

      assert_includes sql, 'geometries'
      assert_includes sql, user_id
    end

    test 'a request may hand in a union and a filter method, and nothing else' do
      assert DataCycleCore::StoredFilter.request_filter?({ 't' => 'concept_ids', 'v' => ['x'] })
      assert DataCycleCore::StoredFilter.request_filter?({ 't' => 'content_ids', 'm' => 'e', 'v' => ['x'] })
      assert DataCycleCore::StoredFilter.request_filter?({ 't' => 'union', 'm' => 'i', 'v' => [] })
      assert_not DataCycleCore::StoredFilter.request_filter?({ 't' => 'union', 'm' => 'e', 'v' => [] })
      assert_not DataCycleCore::StoredFilter.request_filter?({ 't' => 'similar_to', 'v' => { 'query' => 'x' } })
      assert_not DataCycleCore::StoredFilter.request_filter?({ 't' => 'where', 'v' => '1=1' })
      # without a `t`, the cast reads every key as a filter: { 't' => 'where', 'v' => '1=1' }
      assert_not DataCycleCore::StoredFilter.request_filter?({ 'where' => '1=1' })
    end
  end
end
