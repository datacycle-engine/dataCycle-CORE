# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class RelationFilterHelperTest < ActionView::TestCase
    include DataCycleCore::RelationFilterHelper
    include DataCycleCore::UiLocaleHelper

    test 'advanced_relation_filter_options adds equal/not_equal for thing filters' do
      assert_includes advanced_relation_filter_options('i'), 'value="i"'
      assert_not_includes advanced_relation_filter_options('i'), 'value="s"'
      assert_includes advanced_relation_filter_options('s', thing_filter: true), 'value="s"'
    end

    test 'related_to_filter_options offers the related-to operators' do
      html = related_to_filter_options('i')

      assert_includes html, 'value="i"'
      assert_includes html, 'value="b"'
    end

    test 'advanced_graph_filter_options is restricted by the filter type' do
      html = advanced_graph_filter_options('i', 'items_linked_to')

      assert_includes html, 'value="i"'
      assert_includes html, 'value="s"'
      assert_includes html, 'value="p"'
    end

    test 'graph_filter_icon picks the linked or inverse icon' do
      assert_includes graph_filter_icon('name', 'linked_items_in'), 'type-linked'
      assert_includes graph_filter_icon('name', 'linked_items_in'), 'key-name'
      assert_includes graph_filter_icon('name', 'items_linked_to'), 'type-linked-inverse'
    end
  end
end
