# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'

module DataCycleCore
  # The set-based concept writes (ConceptScheme#upsert_all_external_concepts, which ImportConcepts
  # runs once per locale, and #insert_all_external_concepts) skip Concept's after_update callbacks:
  # ConceptScheme#concepts_changed enqueues their work for the contents of the concepts they changed.
  class ConceptSchemeBulkChangeTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @external_system = DataCycleCore::ExternalSystem.find_by(identifier: 'local-system')
    end

    def rows(alpha: 'Alpha', beta: 'Beta', beta_order: nil)
      [
        { external_key: 'bulk:alpha', parent_external_key: nil, name: alpha },
        { external_key: 'bulk:beta', parent_external_key: 'bulk:alpha', name: beta, order_a: beta_order }.compact
      ]
    end

    # a scheme of Alpha > Beta and a content classified with Beta, which reaches Alpha as its broader
    def build_tree(change_behaviour: ['trigger_webhooks'])
      @scheme = DataCycleCore::ConceptScheme.create!(name: "Bulk Change #{SecureRandom.hex(4)}", external_system: @external_system, change_behaviour:)
      @scheme.upsert_all_external_concepts(rows)
      beta = DataCycleCore::Concept.find_by!(concept_scheme_id: @scheme.id, external_key: 'bulk:beta')

      @content = DataCycleCore::TestPreparations.create_content(
        template_name: 'PrimaryIcon-Place',
        data_hash: { 'name' => "Bulk Change #{@scheme.id}", 'universal_classifications' => [beta.id] }
      )
    end

    # [class_name, reference, method_name, thing_ids, receivers] per CacheInvalidationDestroyJob enqueue
    def capture_destroy_jobs(&)
      calls = []
      DataCycleCore::CacheInvalidationDestroyJob.stub(:perform_later, ->(*args) { calls << args }, &)
      calls
    end

    # Measured against the clock rather than as a change: a trigger bumping it would write NOW(),
    # which the class-wide test transaction holds at the time the class started.
    def assert_cache_invalidated(&)
      started = Time.zone.now.floor(6)
      perform_enqueued_jobs(&)

      assert_operator(DataCycleCore::Thing.find(@content.id).cache_valid_since, :>=, started)
    end

    test 'a bulk rename invalidates the api cache of the contents below the renamed concept' do
      build_tree

      assert_cache_invalidated { @scheme.upsert_all_external_concepts(rows(alpha: 'Alpha renamed')) }
    end

    test 'a bulk rename re-exports the contents below the renamed concept' do
      build_tree

      calls = capture_destroy_jobs { @scheme.upsert_all_external_concepts(rows(alpha: 'Alpha renamed')) }

      assert_equal([['DataCycleCore::ConceptScheme', "#{@scheme.id}:0", 'execute_things_webhooks_destroy', [@content.id], nil]], calls)
    end

    # the search index holds the names of the concepts a content carries, not those of their ancestors
    test 'a bulk rename reindexes only the contents carrying the renamed concept' do
      build_tree

      calls = capture_destroy_jobs do
        @scheme.upsert_all_external_concepts(rows(alpha: 'Alpha renamed'))
        @scheme.upsert_all_external_concepts(rows(alpha: 'Alpha renamed', beta: 'Beta renamed'))
        @scheme.upsert_all_external_concepts(rows(alpha: 'Alpha renamed', beta: 'Beta renamed').map { |row| row.merge(description: 'Described') })
      end

      assert_equal([[@content.id]], calls.select { |call| call.third == 'update_things_search' }.map(&:fourth))
      assert_equal(3, calls.count { |call| call.third == 'execute_things_webhooks_destroy' })
    end

    # the invalidation rides on the fan-out job, which a scheme that sends no webhooks gets without receivers
    test 'a bulk rename in a scheme that sends no webhooks still invalidates the api cache' do
      build_tree(change_behaviour: [])

      calls = capture_destroy_jobs { @scheme.upsert_all_external_concepts(rows(alpha: 'Alpha renamed')) }

      assert_equal([], calls.find { |call| call.third == 'execute_things_webhooks_destroy' }.fifth)
      assert_cache_invalidated { @scheme.upsert_all_external_concepts(rows(alpha: 'Alpha renamed again')) }
    end

    test 'a bulk write that renames nothing enqueues nothing' do
      build_tree

      calls = capture_destroy_jobs do
        @scheme.upsert_all_external_concepts(rows)
        @scheme.upsert_all_external_concepts(rows(beta_order: 5))
        @scheme.upsert_all_external_concepts(rows + [{ external_key: 'bulk:gamma', parent_external_key: 'bulk:alpha', name: 'Gamma' }])
      end

      assert_empty(calls)
    end

    # ImportConcepts upserts once per locale, and a translation leaves internal_name as it is
    test 'a bulk write that adds a translation counts as a change' do
      build_tree

      calls = capture_destroy_jobs do
        I18n.with_locale(:en) { @scheme.upsert_all_external_concepts(rows(beta: 'Beta EN')) }
      end

      assert_includes(calls.flat_map(&:fourth), @content.id)
    end

    # the classifications.yml import never overwrites a name, but adds the locales a concept lacks
    test 'insert_all_external_concepts counts a translation it adds as a change' do
      build_tree

      calls = capture_destroy_jobs do
        I18n.with_locale(:en) { @scheme.insert_all_external_concepts(rows(alpha: 'Alpha EN')) }
        @scheme.insert_all_external_concepts(rows(alpha: 'Alpha not applied'))
      end

      assert_equal(1, calls.count { |call| call.third == 'execute_things_webhooks_destroy' })
      assert_equal('Alpha', DataCycleCore::Concept.find_by!(concept_scheme_id: @scheme.id, external_key: 'bulk:alpha').internal_name)
    end

    # what Concept#move_to_scheme does for a move in the admin, the upsert owes a new parent
    test 'a bulk move refreshes the contents below the moved concept and bumps its updated_at' do
      build_tree
      @scheme.upsert_all_external_concepts([{ external_key: 'bulk:gamma', parent_external_key: nil, name: 'Gamma' }])
      beta = DataCycleCore::Concept.find_by!(concept_scheme_id: @scheme.id, external_key: 'bulk:beta')
      moved_beta = rows.last.merge(parent_external_key: 'bulk:gamma')

      calls = capture_destroy_jobs { @scheme.upsert_all_external_concepts([moved_beta]) }

      assert_equal('Gamma', beta.reload.parent.internal_name)
      assert_equal([[@content.id]], calls.select { |call| call.third == 'update_things_search' }.map(&:fourth))
      assert_operator(beta.updated_at, :>, beta.created_at)
      assert_cache_invalidated { @scheme.upsert_all_external_concepts([moved_beta.merge(parent_external_key: 'bulk:alpha')]) }
    end

    # concepts are unique per external system, so a row of another scheme's concept moves it over
    test 'a bulk move into another scheme refreshes the contents of the moved concept' do
      build_tree
      other = DataCycleCore::ConceptScheme.create!(name: "Bulk Change #{SecureRandom.hex(4)}", external_system: @external_system, change_behaviour: [])

      calls = capture_destroy_jobs { other.upsert_all_external_concepts([rows.last.merge(parent_external_key: nil)]) }

      assert_equal(other.id, DataCycleCore::Concept.find_by!(external_system_id: @external_system.id, external_key: 'bulk:beta').concept_scheme_id)
      assert_equal([[@content.id]], calls.select { |call| call.third == 'execute_things_webhooks_destroy' }.map(&:fourth))
      assert_equal(["#{other.id}:0"], calls.map(&:second).uniq)
    end

    # parent_tag_name stores the name of the classification's parent, opted in with
    # recompute_on_classification_change on 'Tags'
    test 'a bulk rename recomputes a stored parent name on the contents below the renamed concept' do
      tag3 = DataCycleCore::Concept.for_tree('Tags').with_name('Tag 3').first
      nested_tag = DataCycleCore::Concept.for_tree('Tags').with_name('Nested Tag 1').first
      content = DataCycleCore::TestPreparations.create_content(
        template_name: 'ComputeTreeLabel-Place',
        data_hash: { 'name' => 'Below a bulk renamed tag', 'universal_classifications' => [nested_tag.id] }
      )

      assert_equal('Tag 3', DataCycleCore::Thing.find(content.id).get_data_hash['parent_tag_name'])

      perform_enqueued_jobs do
        tag3.concept_scheme.upsert_all_external_concepts([{ external_key: tag3.external_key, parent_external_key: nil, name: 'Tag 3 bulk renamed', uri: tag3.uri }])
      end

      assert_equal('Tag 3 bulk renamed', DataCycleCore::Thing.find(content.id).get_data_hash['parent_tag_name'])
    end
  end
end
