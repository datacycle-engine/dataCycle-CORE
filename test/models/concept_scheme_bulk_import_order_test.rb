# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Redmine #53764: the new concepts of one bulk import without order_a tie on order_a and updated_at,
  # so update_concepts_order_a orders them by internal_name, then external_key. On every level both
  # the external keys and the input rows run against the names, so an order by either fails.
  class ConceptSchemeBulkImportOrderTest < DataCycleCore::TestCases::ActiveSupportTestCase
    test 'new siblings without order_a are ordered by name on every level' do
      scheme = create_scheme
      rows = [
        row('order:1', 'Charlie'),
        row('order:4', 'Zulu', parent: 'order:3'),
        row('order:3', 'Alpha'),
        row('order:2', 'Bravo'),
        row('order:5', 'Yankee', parent: 'order:3')
      ]

      scheme.upsert_all_external_concepts(rows)

      assert_equal([[1, 'Alpha'], [2, 'Yankee'], [3, 'Zulu'], [4, 'Bravo'], [5, 'Charlie']], order_a_and_names(scheme))
    end

    test 'new siblings of the same name are ordered by external_key' do
      scheme = create_scheme

      scheme.upsert_all_external_concepts([row('order:b', 'Same'), row('order:c', 'Same'), row('order:a', 'Same')])

      assert_equal(['order:a', 'order:b', 'order:c'], scheme.concepts.reorder(:order_a).pluck(:external_key))
    end

    test 'new siblings without order_a follow the existing ones, which keep their order' do
      scheme = create_scheme
      scheme.upsert_all_external_concepts([row('order:2', 'Delta', order_a: 1), row('order:1', 'Bravo', order_a: 2)])

      scheme.upsert_all_external_concepts([row('order:4', 'Charlie'), row('order:2', 'Delta'), row('order:5', 'Alpha'), row('order:1', 'Bravo')])

      assert_equal([[1, 'Delta'], [2, 'Bravo'], [3, 'Alpha'], [4, 'Charlie']], order_a_and_names(scheme))
    end

    private

    def create_scheme
      DataCycleCore::ConceptScheme.create!(name: "Bulk Import Order #{SecureRandom.hex(4)}")
    end

    def row(external_key, name, parent: nil, order_a: nil)
      { external_key:, parent_external_key: parent, name:, order_a: }.compact
    end

    def order_a_and_names(scheme)
      scheme.concepts.reorder(:order_a).pluck(:order_a, :internal_name)
    end
  end
end
