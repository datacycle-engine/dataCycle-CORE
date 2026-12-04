# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Content
    module Attributes
      class EmbeddedTest < ActiveSupport::TestCase
        def setup
          # insert embedded (embedded includes linked)
          @cw_temp = DataCycleCore::Thing.count

          linked = DataCycleCore::TestPreparations.create_content(template_name: 'Linked-Place-1', data_hash: DataCycleCore::TestPreparations.load_dummy_data_hash('places', 'linked'), prevent_history: true)
          @linked_id = linked.id
          @linked_objects = [@linked_id]

          @data_set = DataCycleCore::TestPreparations.create_content(template_name: 'Embedded-Entity-Creative-Work-1', data_hash: DataCycleCore::TestPreparations.load_dummy_data_hash('creative_works', 'embedded').merge(
            { 'embedded_creative_work' =>
                [
                  DataCycleCore::TestPreparations
                    .load_dummy_data_hash('creative_works', 'embedded')
                    .merge({ 'linked_place' => [@linked_id] })
                ] }
          ), prevent_history: true)
        end

        test 'setup' do
          returned_data_hash = @data_set.get_data_hash

          expected_hash = DataCycleCore::TestPreparations.load_dummy_data_hash('creative_works', 'embedded').merge(
            { 'embedded_creative_work' =>
                [
                  DataCycleCore::TestPreparations
                    .load_dummy_data_hash('creative_works', 'embedded')
                    .merge({ 'linked_place' => [@linked_id] })
                ] }
          )

          assert_equal(0, @data_set.errors.messages.size)
          assert_equal(
            expected_hash.except('embedded_creative_work'),
            returned_data_hash.compact.except('embedded_creative_work', *DataCycleCore::TestPreparations.excepted_attributes)
          )
          assert_equal(
            expected_hash['embedded_creative_work'].first.except('linked_place'),
            returned_data_hash['embedded_creative_work'].first.except('linked_place', *DataCycleCore::TestPreparations.excepted_attributes)
          )
          assert_equal([@linked_id], returned_data_hash['embedded_creative_work'].first['linked_place'])

          # check consistency of data in DB
          assert_equal(1, DataCycleCore::Thing.where(template_name: 'Embedded-Creative-Work-2').count)
          assert_equal(1, DataCycleCore::Thing.where(template_name: 'Embedded-Entity-Creative-Work-1').count)
          assert_equal(1, DataCycleCore::Thing.where(template_name: 'Linked-Place-1').count)
          assert_equal(2, DataCycleCore::ContentContent.count)
        end

        test 'an embedded item keeps the local_key it carries, and a later push without one leaves it' do
          embedded_data = DataCycleCore::TestPreparations.load_dummy_data_hash('creative_works', 'embedded')
          data_set = DataCycleCore::TestPreparations.create_content(
            template_name: 'Embedded-Entity-Creative-Work-1',
            data_hash: embedded_data.merge('name' => 'Local Key Parent', 'embedded_creative_work' => [embedded_data.merge('local_key' => 'embedded-local-key')]),
            prevent_history: true
          )
          embedded = data_set.embedded_creative_work.first

          assert_equal('embedded-local-key', embedded.local_key)

          data_set.set_data_hash(data_hash: { 'embedded_creative_work' => [embedded_data.merge('id' => embedded.id, 'name' => 'renamed')] }, prevent_history: true)

          assert_equal('embedded-local-key', embedded.reload.local_key)
        end

        test 'insert embedded (embedded includes linked) then delete embedded' do
          data_set = @data_set

          # delete embedded
          assert_predicate(data_set, :has_related?)
          data_hash = data_set.get_data_hash
          data_hash['embedded_creative_work'] = []
          data_set.set_data_hash(data_hash:)
          data_set.save
          returned_data_hash = data_set.get_data_hash
          expected_hash = DataCycleCore::TestPreparations.load_dummy_data_hash('creative_works', 'embedded').merge(
            {
              'embedded_creative_work' => []
            }
          )

          assert_equal(0, data_set.errors.size)
          assert_equal(expected_hash, returned_data_hash.compact.except(*DataCycleCore::TestPreparations.excepted_attributes))

          # check consistency of data in DB
          assert_equal(2, DataCycleCore::Thing.count)
          assert_equal(0, DataCycleCore::ContentContent.count)
        end

        test 'insert multiple embedded(embedded includes linked) then delete embedded' do
          data_set = @data_set
          linked_id = @linked_objects.first

          data_set.set_data_hash(
            data_hash: DataCycleCore::TestPreparations.load_dummy_data_hash('creative_works', 'embedded').merge({
              'embedded_creative_work' => [
                DataCycleCore::TestPreparations.load_dummy_data_hash('creative_works', 'embedded').merge({ 'linked_place' => [linked_id] }),
                DataCycleCore::TestPreparations.load_dummy_data_hash('creative_works', 'embedded').merge({ 'linked_place' => [linked_id] })
              ]
            }),
            prevent_history: true
          )

          assert_includes(data_set.embedded_creative_work.first.parent_templates.pluck(:template_name), data_set.template_name)

          returned_data_hash = data_set.get_data_hash
          expected_hash = DataCycleCore::TestPreparations.load_dummy_data_hash('creative_works', 'embedded').merge({
            'embedded_creative_work' => [
              DataCycleCore::TestPreparations.load_dummy_data_hash('creative_works', 'embedded').merge({ 'linked_place' => [linked_id] }),
              DataCycleCore::TestPreparations.load_dummy_data_hash('creative_works', 'embedded').merge({ 'linked_place' => [linked_id] })
            ]
          })

          assert_equal(0, data_set.errors.size)
          assert_equal(
            expected_hash.except('embedded_creative_work'),
            returned_data_hash.compact.except('embedded_creative_work', *DataCycleCore::TestPreparations.excepted_attributes)
          )
          assert_equal(
            expected_hash['embedded_creative_work'].first.except('linked_place'),
            returned_data_hash['embedded_creative_work'].first.except('linked_place', *DataCycleCore::TestPreparations.excepted_attributes)
          )
          assert_equal([linked_id], returned_data_hash['embedded_creative_work'].first['linked_place'])

          # check consistency of data in DB
          assert_equal(4, DataCycleCore::Thing.count)
          assert_equal(4, DataCycleCore::ContentContent.count)

          assert_equal(
            expected_hash.except('embedded_creative_work'),
            returned_data_hash.compact.except('embedded_creative_work', *DataCycleCore::TestPreparations.excepted_attributes)
          )
          assert_equal(expected_hash['embedded_creative_work'].count, returned_data_hash['embedded_creative_work'].count)

          # delete embedded
          data_hash = data_set.get_data_hash
          data_hash['embedded_creative_work'] = []
          data_set.set_data_hash(data_hash:)
          data_set.save
          returned_data_hash = data_set.get_data_hash
          expected_hash['embedded_creative_work'] = []

          assert_equal(0, data_set.errors.size)
          assert_equal(expected_hash, returned_data_hash.compact.except(*DataCycleCore::TestPreparations.excepted_attributes))

          # check consistency of data in DB
          assert_equal(2, DataCycleCore::Thing.count)
          assert_equal(0, DataCycleCore::ContentContent.count)
        end

        test 'insert embeddedObject, then add another quotation and change order' do
          data_set = @data_set
          linked_id = @linked_objects.first

          data_hash = data_set.get_data_hash
          embedded_creative_work_id = data_hash['embedded_creative_work'][0]['id']
          data_hash['embedded_creative_work'][0]['id'] = embedded_creative_work_id
          data_hash['embedded_creative_work'].push({
            'headline' => 'However beautiful the strategy, you should occasionally look at the results. 2',
            'description' => 'Description goes here juhu! 2',
            'linked_place' => [linked_id]
          })
          data_set.set_data_hash(data_hash:)
          data_set.save
          returned_data_hash = data_set.get_data_hash

          expected_hash = DataCycleCore::TestPreparations.load_dummy_data_hash('creative_works', 'embedded').merge({
            'embedded_creative_work' => [
              DataCycleCore::TestPreparations.load_dummy_data_hash('creative_works', 'embedded').merge({ 'linked_place' => [linked_id] }),
              DataCycleCore::TestPreparations.load_dummy_data_hash('creative_works', 'embedded').merge({ 'linked_place' => [linked_id] })
            ]
          })

          assert_equal(0, data_set.errors.size)
          assert_equal(
            expected_hash.except('embedded_creative_work'),
            returned_data_hash.compact.except('embedded_creative_work', *DataCycleCore::TestPreparations.excepted_attributes)
          )
          assert_equal(2, returned_data_hash['embedded_creative_work'].count)

          # check consistency of data in DB
          assert_equal(4, DataCycleCore::Thing.count)
          assert_equal(4, DataCycleCore::ContentContent.count)

          data_hash['embedded_creative_work'].reverse!
          expected_hash['embedded_creative_work'].reverse!
          data_set.set_data_hash(data_hash:)
          returned_data_hash = data_set.get_data_hash

          assert_predicate data_set.errors, :blank?
          assert_equal(
            expected_hash.except('embedded_creative_work'),
            returned_data_hash.compact.except('embedded_creative_work', *DataCycleCore::TestPreparations.excepted_attributes)
          )
          assert_equal(2, returned_data_hash['embedded_creative_work'].count)

          # check consistency of data in DB
          assert_equal(4, DataCycleCore::Thing.count)
          assert_equal(2, data_set.content_content_a.where(relation_a: 'embedded_creative_work').size)
        end

        # Postgres finds a block under any spelling of its uuid, so the save writes the block an
        # upper-case id names -- and has to keep it rather than count it as dropped.
        test 'an embedded named by its id in upper case stays embedded' do
          block = @data_set.embedded_creative_work.first

          @data_set.set_data_hash(data_hash: { 'embedded_creative_work' => [{ 'id' => block.id.upcase, 'name' => 'renamed block' }] })

          assert_equal [block.id], @data_set.reload.embedded_creative_work.pluck(:id)
          assert_equal 'renamed block', block.reload.name
        end

        # Validators::Embedded#stored_id lets a bare reference in braces through, which downcasing would not match.
        test 'an embedded referenced by its id in braces stays embedded' do
          block = @data_set.embedded_creative_work.first

          assert @data_set.set_data_hash(data_hash: { 'embedded_creative_work' => [{ 'id' => "{#{block.id.upcase}}" }] })
          assert_equal [block.id], @data_set.reload.embedded_creative_work.pluck(:id)
        end
      end
    end
  end
end
