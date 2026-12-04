# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Filter
    module Common
      # Filter::Common::AdvancedNumeric compares the attributes of INDEXED_ATTRIBUTES as one indexed
      # expression instead of testing every value of the array. These pin that both forms answer
      # alike and that the filter keeps reaching the index and the statistics of migrations
      # AddInternalContentScoreIndexToSearches and AddScoreIndexesToSearches: a filter that drifts
      # from either still returns the right rows, only through a Seq Scan and a guessed row count,
      # so nothing else would notice.
      class AdvancedNumericTest < DataCycleCore::TestCases::ActiveSupportTestCase
        INDEXED = 'internal_content_score'
        # Not in INDEXED_ATTRIBUTES, so the filter tests its values one by one.
        ANY_VALUE = 'unindexed_score'

        before(:all) do
          @content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'AdvancedNumericTest' }, prevent_history: true)
          @search_row = DataCycleCore::Search.find_or_create_by!(content_data_id: @content.id, locale: 'de')
        end

        test 'the indexed comparison answers like the test of every value, for every shape a score takes' do
          shapes = [[92.5], [90], [89.9], [0], [-1], :missing, :null]
          bounds = [{ 'min' => '90' }, { 'max' => '90' }, { 'min' => '50', 'max' => '90' }, { 'equals' => '90' }, { 'min' => '', 'max' => '90' }]

          shapes.product(bounds, [:equals_advanced_numeric, :not_equals_advanced_numeric]).each do |values, value, method|
            store(values)

            assert_equal matches?(method, value, ANY_VALUE), matches?(method, value, INDEXED), "#{method} #{value} on #{values.inspect}"
          end
        end

        test 'a value that is no number fails neither the write nor the filter' do
          [['92.5'], ['n/a']].each do |values|
            @search_row.update_columns(advanced_attributes: { INDEXED => values })

            assert_not matches?(:equals_advanced_numeric, { 'min' => '90' }, INDEXED), values.inspect
            assert_not matches?(:not_equals_advanced_numeric, { 'min' => '90' }, INDEXED), values.inspect
          end
        end

        test 'the filter compares the indexed expression, not the values of the array' do
          within = search.equals_advanced_numeric({ 'min' => '50', 'max' => '90' }, INDEXED).query.to_sql
          outside = search.not_equals_advanced_numeric({ 'min' => '50', 'max' => '90' }, INDEXED).query.to_sql

          assert_includes within, "#{indexed_value(INDEXED)} >= 50.0 AND #{indexed_value(INDEXED)} <= 90.0"
          assert_includes outside, "#{indexed_value(INDEXED)} < 50.0 OR #{indexed_value(INDEXED)} > 90.0"
          [within, outside].each do |sql|
            assert_not_includes sql, 'jsonb_array_elements'
            assert_not_includes sql, 'jsonb_path_exists'
          end
        end

        test 'every indexed attribute reaches its index' do
          AdvancedNumeric::INDEXED_ATTRIBUTES.each do |attribute|
            plans = ['>= 90', "< 50 OR #{indexed_value(attribute)} > 90"].map do |condition|
              explain("SELECT 1 FROM searches WHERE #{indexed_value(attribute)} #{condition}")
            end

            plans.each { |plan| assert_match(/index_searches_on_#{attribute}/, plan) }
          end
        end

        # pg_get_indexdef wraps an index column that is no function call in parentheses.
        test 'every indexed attribute has statistics on the expression its index covers' do
          connection = ActiveRecord::Base.connection
          statistics = connection.select_values(<<~SQL.squish)
            SELECT '(' || unnest(pg_get_statisticsobjdef_expressions(oid)) || ')' FROM pg_statistic_ext WHERE stxrelid = 'searches'::regclass
          SQL

          AdvancedNumeric::INDEXED_ATTRIBUTES.each do |attribute|
            index_expression = connection.select_value("SELECT pg_get_indexdef(to_regclass(#{connection.quote("index_searches_on_#{attribute}")}), 1, false)")

            assert_not_nil index_expression, "no index_searches_on_#{attribute}"
            assert_includes statistics, index_expression
          end
        end

        private

        def search
          DataCycleCore::Filter::Search.new(locale: :de)
        end

        def indexed_value(attribute)
          search.send(:indexed_value, attribute)
        end

        def store(values)
          attributes = case values
                       when :null then nil
                       when :missing then {}
                       else { INDEXED => values, ANY_VALUE => values }
                       end

          @search_row.update_columns(advanced_attributes: attributes)
        end

        def matches?(method, value, attribute)
          search.send(method, value.dup, attribute).query.exists?(id: @content.id)
        end

        # Seq Scan off, which the few rows of the test database would otherwise always win. SET LOCAL
        # inside a savepoint ends with it, so the setting does not reach the next test of the class.
        def explain(sql)
          plan = nil

          ActiveRecord::Base.transaction(requires_new: true) do
            ActiveRecord::Base.connection.execute('SET LOCAL enable_seqscan = off')
            plan = ActiveRecord::Base.connection.select_values("EXPLAIN #{sql}").join("\n")
            raise ActiveRecord::Rollback
          end

          plan
        end
      end
    end
  end
end
