# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class DashboardFilterHelperTest < ActionView::TestCase
    include DataCycleCore::DashboardFilterHelper
    include DataCycleCore::UiLocaleHelper

    test 'advanced_attribute_filter_options returns the operators for each advanced type' do
      assert_equal 6, advanced_attribute_filter_options('string').size
      assert_equal 4, advanced_attribute_filter_options('concept_ids').size
      assert_nil advanced_attribute_filter_options('boolean')
      assert_equal 2, advanced_attribute_filter_options('something_else').size
    end

    test 'selected_filter_params maps the filter category to button config' do
      assert_equal({ buttons: false, container_classes: 'user-force-filter' }, selected_filter_params({ 'c' => 'uf' }, {}))
      assert_equal({ buttons: 'a', container_classes: 'advanced-tags' }, selected_filter_params({ 'c' => 'a' }, {}))
      assert_equal({ buttons: false }, selected_filter_params({ 'c' => 'p' }, {}))
      assert_equal({ buttons: 'd' }, selected_filter_params({ 'c' => 'x' }, {}))
      assert_equal({ buttons: 'h', container_classes: 'hidden-filter' }, selected_filter_params({ 'c' => 'd' }, { hidden_filter: [{ 'c' => 'd' }] }))
    end

    test 'filter_to_hidden_fields renders nested hidden fields' do
      assert_includes filter_to_hidden_fields('f', 'val'), 'value="val"'
      assert_includes filter_to_hidden_fields('f', ['a', 'b']), 'name="f[]"'
      assert_includes filter_to_hidden_fields('f', { 'x' => 'y' }), 'name="f[x]"'
    end

    test 'conditional_filter_accordion wraps the block in a section or accordion' do
      assert_nil conditional_filter_accordion({ filter: nil }) { 'body' }
      assert_includes conditional_filter_accordion({ filter: 'present' }) { 'body' }, '<section'
      assert_includes conditional_filter_accordion({ filter: 'present', collapse: 'open' }) { 'body' }, 'accordion'
    end

    test 'the id-to-value helpers return empty for blank values' do
      assert_equal [], union_ids_to_value(nil)
      assert_equal [], thing_ids_to_value(nil)
      assert_nil union_values_to_options(nil)
      assert_nil thing_values_to_options(nil)
      assert_nil relation_filter_items('value', 'p')
    end

    test 'in_schedule_tag_title falls back to the filter translation' do
      assert_predicate in_schedule_tag_title('other', 'Title', 'key'), :present?
      assert_equal 'mykey', in_schedule_tag_title('in_schedule', 'Title', 'mykey')
    end

    test 'in_schedule_filter_title renders a span for non schedule filters' do
      assert_includes in_schedule_filter_title('other', 'name', 'Title', 'identifier'), '<span'
    end

    test 'concept_filter_columns lists an unassignable concept only as the way to an assignable child' do
      concept = ->(id, assignable, children = []) { struct_double(id:, assignable:, children:) }
      grandchild = concept.call('a1a', true)
      child = concept.call('a1', true, [grandchild])
      leaf = concept.call('a2', true)
      assignable_root = concept.call('a', true, [child, leaf])
      way_child = concept.call('c1', true)
      way_root = concept.call('c', false, [way_child])
      dead_end = concept.call('b', false, [concept.call('b1', false)])

      columns = concept_filter_columns([assignable_root, dead_end, way_root])

      assert_equal({ nil => [assignable_root, way_root], 'a' => [child, leaf], 'c' => [way_child], 'a1' => [grandchild] }, columns)
      assert_equal [nil, 'a', 'c', 'a1'], columns.keys, 'a column must follow the column holding its parent concept'
    end

    test 'concept_filter_columns is empty when no concept is listed' do
      assert_empty concept_filter_columns([struct_double(id: 'b', assignable: false, children: [])])
    end
  end
end
