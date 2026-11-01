# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class AggregateFeatureTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @aggregate_before_state = DataCycleCore.features[:aggregate].deep_dup
      DataCycleCore.features[:aggregate][:enabled] = true
      DataCycleCore::Feature::Aggregate.reload

      @content1 = create_content('Aggregate', { name: 'HEADLINE - NO TAGS 1' })
      @content2 = create_content('Aggregate', { name: 'HEADLINE - NO TAGS 2' })
      I18n.with_locale(:en) do
        @content2.set_data_hash(data_hash: { name: 'HEADLINE - NO TAGS 2 EN' })
        perform_enqueued_jobs
      end
      @external_source = DataCycleCore::ExternalSystem.first
      @aggregate_content = create_content('Aggregate (Aggregate)', { aggregate_for: [@content1.id] })
    end

    after(:all) do
      DataCycleCore.features = DataCycleCore.features.except(:aggregate)
        .merge({ aggregate: @aggregate_before_state })
      DataCycleCore::Feature::Aggregate.reload
    end

    test 'aggregate_content and contents get correct aggregate_type' do
      assert_equal 'aggregate', @aggregate_content.aggregate_type
      assert_equal 'belongs_to_aggregate', @content1.aggregate_type
      assert_equal 'default', @content2.aggregate_type
      assert_equal 'HEADLINE - NO TAGS 1', @aggregate_content.name
    end

    test 'aggregate_content and contents get correct aggregate_type after update' do
      @aggregate_content.set_data_hash(data_hash: { aggregate_for: [@content2.id] })
      perform_enqueued_jobs

      assert_equal 'aggregate', @aggregate_content.aggregate_type
      assert_equal 'default', @content1.reload.aggregate_type
      assert_equal 'belongs_to_aggregate', @content2.reload.aggregate_type
      assert_equal 'HEADLINE - NO TAGS 2', @aggregate_content.name
    end

    test 'aggregate_content gets updated in all languages' do
      @aggregate_content.set_data_hash(data_hash: { aggregate_for: [@content2.id] })
      I18n.with_locale(:en) do
        @aggregate_content.set_data_hash(data_hash: { aggregate_for: [@content2.id] })
      end
      perform_enqueued_jobs

      assert_equal [:de, :en], @aggregate_content.translated_locales
      assert_equal 'HEADLINE - NO TAGS 2', @aggregate_content.name
      assert_equal 'HEADLINE - NO TAGS 2 EN', I18n.with_locale(:en) { @aggregate_content.name }
    end

    test 'aggregate_content and contents get correct aggregate_type when deleted' do
      @aggregate_content.destroy

      assert_equal 'default', @content1.reload.aggregate_type
      assert_equal 'default', @content2.reload.aggregate_type
    end

    test 'aggregate_content gets update after content is changed' do
      assert_equal 'HEADLINE - NO TAGS 1', @aggregate_content.name

      @content1.set_data_hash(data_hash: { name: 'HEADLINE - NO TAGS 1 NEW' })
      perform_enqueued_jobs

      assert_equal 'HEADLINE - NO TAGS 1 NEW', @aggregate_content.reload.name
    end

    test 'aggregate content has correct external syncs' do
      @content1.update(external_source_id: @external_source.id, external_key: '1')

      assert_equal(
        @content1.external_syncs_as_property_values,
        @aggregate_content.external_syncs_as_property_values
      )
      @content2.add_external_system_data(@external_source, { name: 'HEADLINE - NO TAGS 2' }, 'success', 'export', '2')

      @aggregate_content.set_data_hash(data_hash: { aggregate_for: [@content1.id, @content2.id] })
      perform_enqueued_jobs

      assert_equal(
        @content1.external_syncs_as_property_values + @content2.external_syncs_as_property_values,
        @aggregate_content.external_syncs_as_property_values
      )
    end

    test 'aggregate content merges unknown classifications into universal_classifications' do
      concept_id = DataCycleCore::Concept.for_tree('Tags').pick(:id)
      content = create_content('Computed-Common-attribute_value_from_first_existing_linked', { name: 'Entity with Aggregate 2', classification_value: [concept_id] })
      @aggregate_content.set_data_hash(data_hash: { aggregate_for: [@content1.id, content.id] })
      perform_enqueued_jobs

      assert_equal [concept_id], @aggregate_content.universal_classifications.pluck(:id)
    end

    # [#51679] A save adding a locale computes the aggregate's properties from aggregate_for, which a
    # partial write such as Mcp::ContentWriter#update leaves out of its data.
    test 'a partial write adding a locale computes the aggregate properties in it' do
      content = create_content('Aggregate', { name: 'Partial Locale Linked' })
      aggregate = create_content('Aggregate (Aggregate)', { name: 'Partial Locale Aggregate', aggregate_for: [content.id] })
      I18n.with_locale(:en) { update_content(content, { name: 'Partial Locale Linked EN' }) }

      I18n.with_locale(:en) { update_content(aggregate, { name_override: 'Override EN' }) }

      assert_equal('Partial Locale Linked EN', I18n.with_locale(:en) { aggregate.reload.name })
    end
  end
end
