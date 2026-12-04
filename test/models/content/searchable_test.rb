# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Content
    # Coverage for the Content::Searchable scopes / class methods (mixed into Thing).
    class SearchableTest < DataCycleCore::TestCases::ActiveSupportTestCase
      before(:all) do
        @local_system = DataCycleCore::ExternalSystem.find_by(identifier: 'local-system')
      end

      def thing
        DataCycleCore::Thing
      end

      test 'simple where-based scopes build executable queries' do
        assert_kind_of(Integer, thing.with_content_type('entity').count)
        assert_kind_of(Integer, thing.without_template_names('Artikel').count)
        assert_kind_of(Integer, thing.with_template_names('Artikel').count)
      end

      test 'template-schema scopes build relations' do
        # reference thing_templates → build only (no #count, which would need the join)
        assert_kind_of(ActiveRecord::Relation, thing.with_schema_type('creative_work'))
        assert_kind_of(ActiveRecord::Relation, thing.with_default_data_type(['Artikel']))
      end

      test 'expired_not_release_id respects the Releasable feature' do
        DataCycleCore::Feature::Releasable.stub(:enabled?, false) do
          assert_nil(thing.expired_not_release_id('x'))
        end

        DataCycleCore::Feature::Releasable.stub(:enabled?, true) do
          assert_kind_of(ActiveRecord::Relation, thing.expired_not_release_id(SecureRandom.uuid))
        end
      end

      test 'expired_not_life_cycle_id respects the LifeCycle feature' do
        DataCycleCore::Feature::LifeCycle.stub(:attribute_keys, []) do
          assert_nil(thing.expired_not_life_cycle_id('x'))
        end

        DataCycleCore::Feature::LifeCycle.stub(:attribute_keys, ['life_cycle']) do
          assert_kind_of(ActiveRecord::Relation, thing.expired_not_life_cycle_id(SecureRandom.uuid))
        end
      end

      test 'by_external_system returns none for a blank id and builds a join otherwise' do
        assert_equal(0, thing.by_external_system(nil).count)
        assert_kind_of(ActiveRecord::Relation, thing.by_external_system(@local_system.id))
      end

      test 'by_external_key prefers the content whose primary origin the key is' do
        _holder, imported = contents_sharing_a_key('searchable-by-external-key')

        assert_equal(imported.id, thing.by_external_key(@local_system.id, 'searchable-by-external-key').first.id)
      end

      test 'by_external_system lists the contents imported from the system first' do
        holder, imported = contents_sharing_a_key('searchable-by-external-system')

        assert_equal([imported.id, holder.id], thing.where(id: [holder.id, imported.id]).by_external_system(@local_system.id).pluck(:id))
      end

      test 'by_current_identified_syncs_subquery resolves current ids' do
        @local_system.stub(:default_options, { 'current_instance_identifiers' => ['id1'] }) do
          syncs = [{ 'identifier' => 'id1', 'external_key' => SecureRandom.uuid }]
          subquery, = thing.by_current_identified_syncs_subquery(@local_system, syncs)

          assert_kind_of(String, subquery)
        end
      end

      test 'by_primary_sync_subquery resolves the primary system' do
        syncs = [{ 'primary' => true, 'external_key' => 'pk', 'identifier' => 'local-system' }]
        subquery, = thing.by_primary_sync_subquery(@local_system, syncs)

        assert_kind_of(String, subquery)
      end

      test 'by_existing_syncs_subquery builds a subquery per existing sync' do
        syncs = [{ 'identifier' => 'local-system', 'external_key' => 'ek' }]

        @local_system.stub(:default_options, {}) do
          result = thing.by_existing_syncs_subquery(@local_system, syncs)

          assert_kind_of(String, result.first&.first)
        end
      end

      # The content holding the key as its id has the higher id, so an order by id alone puts the
      # content holding it as its origin first.
      test 'first_by_external_key_or_id takes the id before the origin, and no lookup walks every content' do
        by_origin, by_id = Array.new(2) { |i| DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: "Key or id #{i}" }) }.sort_by(&:id)
        by_origin.update!(external_source_id: @local_system.id, external_key: by_id.id)
        origin_only = SecureRandom.uuid
        by_id.update!(external_source_id: @local_system.id, external_key: origin_only)

        assert_equal(by_id.id, thing.first_by_external_key_or_id(by_id.id, @local_system.id)&.id)
        assert_equal(by_id.id, thing.first_by_external_key_or_id(origin_only, @local_system.id)&.id)
        assert_equal(by_id.id, thing.first_by_external_key_or_id(by_id.id, nil)&.id)
        assert_nil(thing.first_by_external_key_or_id(SecureRandom.uuid, @local_system.id))

        plans = explained_plans { thing.first_by_external_key_or_id(SecureRandom.uuid, @local_system.id) }

        assert_predicate(plans, :present?)
        assert_empty(plans.grep(/SubPlan/), plans.join("\n"))
      end

      private

      # @return [Array<String>] the EXPLAIN output of every statement the block sends
      def explained_plans
        statements = []
        subscriber = ActiveSupport::Notifications.subscribe('sql.active_record') do |*, payload|
          statements << [payload[:sql], payload[:binds]] if payload[:sql].start_with?('SELECT')
        end
        yield
        ActiveSupport::Notifications.unsubscribe(subscriber)
        statements.map { |sql, binds| thing.connection.explain(sql, binds) }
      end

      # Two contents holding +key+ of @local_system, the one with the lower id in a duplicate sync and
      # the other as its primary origin, so that an order by id alone puts the holder first.
      def contents_sharing_a_key(key)
        holder, imported = Array.new(2) { |i| DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: "Searchable #{key} #{i}" }) }.sort_by(&:id)
        holder.external_system_syncs.create!(external_system: @local_system, external_key: key, sync_type: 'duplicate')
        imported.update!(external_source_id: @local_system.id, external_key: key)

        [holder, imported]
      end
    end
  end
end
