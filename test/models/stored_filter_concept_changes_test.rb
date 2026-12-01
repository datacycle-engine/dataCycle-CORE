# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Redmine #53230, #53006: swapping or removing an id in the parameters of stored filters is raw SQL,
  # which skips the after_save that rebuilds their SQL function, so Collection.replace_id_in_parameters
  # and .remove_concept_id_from_parameters rebuild every function naming the id - that of a filter
  # nesting another one included.
  class StoredFilterConceptChangesTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @user = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
    end

    test 'after a merge the functions of a filter on the merged concept and of one nesting it select what the filter selects' do
      scheme = DataCycleCore::ConceptScheme.create!(name: "SF Merge #{SecureRandom.hex(4)}")
      source = scheme.create_concept('S')
      target = scheme.create_concept('T')
      thing_ids = [source, target].map { |concept| classified_content(concept).id }.sort
      filter = create_filter([concept_filter(source)])
      nesting = create_filter([nested_filter(filter)])

      source.merge_with(target)

      assert_equal [target.id], filter.reload.parameters.first['v']
      assert_equal thing_ids, filter.thing_ids.sort
      assert_equal thing_ids, function_ids(filter)
      assert_equal thing_ids, function_ids(nesting)
    end

    test 'a data correction swapping a concept scheme needs nothing but replace_id_in_parameters' do
      from = DataCycleCore::ConceptScheme.create!(name: "SF Swap From #{SecureRandom.hex(4)}")
      to = DataCycleCore::ConceptScheme.create!(name: "SF Swap To #{SecureRandom.hex(4)}")
      thing = classified_content(to.create_concept('C'))
      filter = create_filter([{ 'c' => 'a', 'm' => 'i', 'n' => 'Baum', 't' => 'concept_scheme_ids', 'v' => [from.id] }])

      DataCycleCore::Collection.replace_id_in_parameters(from.id, to.id)

      assert_equal [to.id], filter.reload.parameters.first['v']
      assert_equal [thing.id], function_ids(filter)
    end

    # Postgres refuses to replace a function returning another type, and the failed CREATE OR REPLACE
    # aborts the merge's transaction unless the rebuild runs in a savepoint of its own. The broken filter's
    # id sorts first, so the other one is rebuilt only if the loop goes on past the failure.
    test 'a filter whose function cannot be rebuilt is reported, and neither the merge nor the other filters are held up' do
      scheme = DataCycleCore::ConceptScheme.create!(name: "SF Broken #{SecureRandom.hex(4)}")
      source = scheme.create_concept('S')
      target = scheme.create_concept('T')
      thing = classified_content(target)
      broken = create_filter([concept_filter(source)], id: '00000000-0000-4000-8000-000000000000')
      ActiveRecord::Base.connection.execute("DROP FUNCTION public.#{broken.sql_representation_name}()")
      ActiveRecord::Base.connection.execute("CREATE FUNCTION public.#{broken.sql_representation_name}() RETURNS SETOF text LANGUAGE sql AS $$ SELECT '#{source.id}' $$")
      filter = create_filter([concept_filter(source)])

      assert_error_reported(ActiveRecord::StatementInvalid) { source.merge_with(target) }

      assert_not DataCycleCore::Concept.exists?(source.id)
      assert_equal [thing.id], function_ids(filter)
    end

    # Results cannot tell a stale function apart here: the contents of a destroyed concept have lost it,
    # so a body still naming it selects the same. The body is checked instead.
    test 'after a concept and a concept scheme are destroyed the functions no longer name them' do
      scheme = DataCycleCore::ConceptScheme.create!(name: "SF Destroy #{SecureRandom.hex(4)}")
      kept = scheme.create_concept('K')
      destroyed = scheme.create_concept('D')
      destroyed_scheme = DataCycleCore::ConceptScheme.create!(name: "SF Destroy Scheme #{SecureRandom.hex(4)}")
      thing = classified_content(kept)
      [destroyed, destroyed_scheme.create_concept('C')].each { |concept| classified_content(concept) }
      filter = create_filter([concept_filter(kept, destroyed), { 'c' => 'a', 'm' => 'i', 'n' => 'Baum', 't' => 'concept_scheme_ids', 'v' => [scheme.id, destroyed_scheme.id] }])
      nesting = create_filter([nested_filter(filter)])

      destroyed.destroy!
      destroyed_scheme.destroy!

      assert_equal [thing.id], filter.reload.thing_ids
      [filter, nesting].each do |stored_filter|
        assert_equal [thing.id], function_ids(stored_filter)
        assert_not_includes function_body(stored_filter), destroyed.id
        assert_not_includes function_body(stored_filter), destroyed_scheme.id
      end
    end

    private

    def create_filter(parameters, **)
      DataCycleCore::StoredFilter.create!(name: "SF #{SecureRandom.hex(4)}", user_id: @user.id, language: ['de'], parameters:, **)
    end

    def concept_filter(*concepts)
      { 'c' => 'a', 'm' => 'i', 'n' => concepts.first.concept_scheme.name, 't' => 'concept_ids', 'v' => concepts.map(&:id) }
    end

    def nested_filter(stored_filter)
      { 'c' => 'a', 'm' => 'i', 'n' => 'filter_ids', 't' => 'filter_ids', 'v' => [stored_filter.id] }
    end

    def classified_content(concept)
      create_content('POI', { name: "SF #{SecureRandom.hex(4)}", universal_classifications: [concept.id] })
    end

    def function_ids(stored_filter)
      ActiveRecord::Base.connection.select_values("SELECT * FROM public.#{stored_filter.sql_representation_name}()").sort
    end

    def function_body(stored_filter)
      ActiveRecord::Base.connection.select_value(ActiveRecord::Base.sanitize_sql_array(['SELECT prosrc FROM pg_proc WHERE proname = ?', stored_filter.sql_representation_name]))
    end
  end
end
