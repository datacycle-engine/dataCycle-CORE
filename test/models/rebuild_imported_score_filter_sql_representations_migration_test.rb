# frozen_string_literal: true

require 'test_helper'
require DataCycleCore::Engine.root.join('db', 'data_migrate', '20261201090121_rebuild_imported_score_filter_sql_representations')

module DataCycleCore
  # [#53749] The migration rebuilds the SQL functions that still test every value of content_score or
  # feratel_content_score and leaves every other function as it is, including one testing every value
  # of an attribute without an index of its own.
  class RebuildImportedScoreFilterSqlRepresentationsMigrationTest < DataCycleCore::TestCases::ActiveSupportTestCase
    test 'rebuilds the functions testing every value of either score and names the ones it cannot rebuild' do
      stale = ['content_score', 'feratel_content_score'].index_with do |attribute|
        create_filter(attribute).tap { |stored_filter| replace_body(stored_filter, every_value_body(attribute)) }
      end
      unknown_method = create_filter('content_score')
      unknown_method.update_columns(parameters: [{ 'c' => 'a', 'm' => 'i', 'n' => 'Unknown', 't' => 'instance_eval', 'v' => '1' }])
      replace_body(unknown_method, every_value_body('content_score'))
      unindexed = create_filter('height')
      replace_body(unindexed, every_value_body('height'))
      migration = RebuildImportedScoreFilterSqlRepresentations.new
      said = []

      migration.stub(:say, ->(message, *) { said << message }) { migration.up }

      stale.each do |attribute, stored_filter|
        assert_includes body(stored_filter), "searches.advanced_attributes -> '#{attribute}' -> 0"
        assert_not_includes body(stored_filter), 'jsonb_array_elements'
      end
      assert_equal every_value_body('content_score'), body(unknown_method)
      assert(said.any? { |message| message.start_with?("#{unknown_method.id} #{unknown_method.name.inspect}: DataCycleCore::Error::Filter::UnknownFilterMethodError") })
      assert_equal every_value_body('height'), body(unindexed)
    end

    private

    def create_filter(attribute)
      DataCycleCore::StoredFilter.create!(
        name: "Score #{SecureRandom.hex(4)}",
        parameters: [{ 'c' => 'a', 'm' => 'i', 'n' => attribute, 'q' => 'numeric', 't' => 'advanced_attributes', 'v' => { 'min' => '90', 'max' => '' } }],
        language: ['de'],
        user_id: DataCycleCore::User.find_by(email: 'tester@datacycle.at').id
      )
    end

    # A body comparing +attribute+ the way Filter::Common::AdvancedNumeric does for an attribute without
    # an index of its own, as it did for both scores before AddScoreIndexesToSearches.
    def every_value_body(attribute)
      "SELECT content_data_id FROM searches WHERE EXISTS(SELECT 1 FROM jsonb_array_elements(searches.advanced_attributes -> '#{attribute}') pil WHERE '[90.0,]'::numrange @> (pil)::decimal)"
    end

    def replace_body(stored_filter, sql)
      ActiveRecord::Base.connection.execute(<<~SQL.squish)
        CREATE OR REPLACE FUNCTION public.#{stored_filter.sql_representation_name}() RETURNS SETOF uuid LANGUAGE sql STABLE AS $body$#{sql}$body$
      SQL
    end

    def body(stored_filter)
      ActiveRecord::Base.connection.select_value("SELECT prosrc FROM pg_proc WHERE proname = '#{stored_filter.sql_representation_name}'")
    end
  end
end
