# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Content
    # Covers DataCycleCore::Content::ExternalPrimarySync::RelationExtension: the two former column
    # names stay queryable on Thing, answered from the primary external_system_syncs row.
    class ExternalPrimarySyncTest < DataCycleCore::TestCases::ActiveSupportTestCase
      before(:all) do
        @system = DataCycleCore::ExternalSystem.first
        @imported = create_content('Artikel', { name: 'Primary Sync Imported' })
        @imported.update!(external_source_id: @system.id, external_key: 'primary-sync-imported')
        @editorial = create_content('Artikel', { name: 'Primary Sync Editorial' })
      end

      test 'find_by answers both names from the primary sync' do
        assert_equal(@imported.id, DataCycleCore::Thing.find_by(external_source_id: @system.id, external_key: 'primary-sync-imported')&.id)
        assert_equal(@imported.id, DataCycleCore::Thing.find_by(external_key: 'primary-sync-imported')&.id)
        assert_nil(DataCycleCore::Thing.find_by(external_source_id: @system.id, external_key: 'primary-sync-missing'))
      end

      # A fixture table is too small for the planner to prefer one index over another, so this pins
      # the index the lookup needs: without it, a primary origin is found by key alone through the
      # trigram index, 14 ms per key on VTG against 0.05 ms.
      test 'a key looked up without its system has a btree, as things.external_key had' do
        index = DataCycleCore::ExternalSystemSync.connection.indexes(:external_system_syncs).find { |i| i.name == 'index_ess_on_primary_external_key' }

        assert_equal(['external_key'], index&.columns)
        assert_equal("(is_primary AND ((syncable_type)::text = 'DataCycleCore::Thing'::text))", index&.where)
        assert_includes(DataCycleCore::Thing.where(external_key: 'k').to_sql, %("external_system_syncs"."is_primary" = TRUE AND "external_system_syncs"."syncable_type" = 'DataCycleCore::Thing'))
      end

      test 'an unscoped relation and an association answer the names too, and where.not still chains' do
        assert(DataCycleCore::Thing.unscoped.where(external_source_id: nil).exists?(id: @editorial.id))
        assert_equal([@imported.id], DataCycleCore::Thing.unscoped.where(external_key: 'primary-sync-imported').pluck(:id))
        assert_equal([@imported.id], @system.imported_things.where(external_key: 'primary-sync-imported').pluck(:id))
        assert_equal([@imported.id], DataCycleCore::Thing.unscoped.where(external_key: 'primary-sync-imported').where.not(id: @editorial.id).pluck(:id))
      end

      test 'the names combine with real columns, lists and earlier conditions' do
        assert_equal([@imported.id], DataCycleCore::Thing.where(template_name: 'Artikel', external_key: ['primary-sync-imported', 'primary-sync-missing']).pluck(:id))
        assert_equal([@imported.id], DataCycleCore::Thing.where(template_name: 'Artikel').where(external_source_id: @system.id).where(external_key: 'primary-sync-imported').pluck(:id))
      end

      test 'an origin without a key can be promoted back after a demote' do
        content = create_content('Artikel', { name: 'Primary Sync Keyless Demote' })
        content.update!(external_source_id: @system.id)

        assert_nil(content.reload.external_key)

        content.demote_primary_external_system
        content.switch_primary_external_system(content.external_system_syncs.find_by!(external_system_id: @system.id))
        content.reload

        assert_equal([@system.id, content.id], [content.external_source_id, content.external_key])
      end

      test 'a nil system means no origin, and with a key nothing at all' do
        without_origin = DataCycleCore::Thing.where(external_source_id: nil)

        assert(without_origin.exists?(id: @editorial.id))
        assert_not(without_origin.exists?(id: @imported.id))
        assert_nil(DataCycleCore::Thing.find_by(template_name: 'Artikel', external_source_id: nil, external_key: 'primary-sync-missing'))
        assert_empty(DataCycleCore::Thing.where(external_source_id: nil, external_key: 'primary-sync-imported'))
      end

      test 'nil in a list, and a nil key, take in the contents without an origin as the columns did' do
        keyless = create_content('Artikel', { name: 'Primary Sync Keyless' })
        keyless.update!(external_source_id: @system.id)
        ids = [@imported.id, @editorial.id, keyless.id]

        assert_equal(ids.sort, DataCycleCore::Thing.where(id: ids, external_source_id: [nil, @system.id]).pluck(:id).sort)
        assert_equal([@editorial.id], DataCycleCore::Thing.where(id: ids, external_source_id: [nil]).pluck(:id))
        assert_equal([@editorial.id, keyless.id].sort, DataCycleCore::Thing.where(id: ids, external_key: nil).pluck(:id).sort)
        assert_equal([@imported.id, @editorial.id, keyless.id].sort, DataCycleCore::Thing.where(id: ids, external_key: [nil, 'primary-sync-imported']).pluck(:id).sort)
        assert_equal([@imported.id], DataCycleCore::Thing.where(id: ids, external_source_id: [nil, @system.id], external_key: 'primary-sync-imported').pluck(:id))
        assert_equal([@editorial.id, keyless.id].sort, DataCycleCore::Thing.where(id: ids, external_source_id: [nil, @system.id], external_key: nil).pluck(:id).sort)
      end

      test 'a version still names its external system through the column thing_histories keeps' do
        @imported.to_history
        history = DataCycleCore::Thing::History.find_by!(thing_id: @imported.id)

        assert_equal(@system, history.external_source)
        assert_includes(@system.thing_histories.to_a, history)
      end

      # A fixture database is answered fast by any plan; what scales to millions of imported contents
      # is the anti-join, which Postgres builds from a NOT EXISTS but never from a NOT IN or an OR.
      test 'the forms with nil run as an anti-join' do
        connection = DataCycleCore::Thing.connection

        [
          DataCycleCore::Thing.without_primary_external_origin,
          DataCycleCore::Thing.where(external_source_id: nil),
          DataCycleCore::Thing.where(external_source_id: [nil, @system.id]),
          DataCycleCore::Thing.where(external_key: nil)
        ].each do |relation|
          assert_includes(connection.select_values("EXPLAIN #{relation.to_sql}").join("\n"), 'Anti Join', relation.to_sql)
        end
      end
    end
  end
end
