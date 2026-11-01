# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Content
    module Attributes
      # [#45471] Collection properties as typed attributes (Attributes::CollectionAttributes):
      # assignment stays in memory with dirty tracking, the Thing's save persists the
      # content_collection_links through autosave, and the order of the ids is part of the value.
      class CollectionAttributesTest < DataCycleCore::TestCases::ActiveSupportTestCase
        before(:all) do
          user = DataCycleCore::User.find_by(email: 'admin@datacycle.at')
          @first = DataCycleCore::WatchList.create!(full_path: 'Collection Attributes 1', user:)
          @second = DataCycleCore::WatchList.create!(full_path: 'Collection Attributes 2', user:)
          @third = DataCycleCore::StoredFilter.create!(name: 'Collection Attributes 3', user:, language: ['de'])
          @content = DataCycleCore::TestPreparations.create_content(template_name: 'Entity-With-Collection-Link', data_hash: { name: 'Collection Attributes' })
        end

        def fresh_content
          DataCycleCore::Thing.find(@content.id)
        end

        def persisted_links(content)
          DataCycleCore::ContentCollectionLink.where(thing_id: content.id, relation: 'collections').order(:order_a).pluck(:collection_id, :order_a)
        end

        def link_rows(content)
          content.content_collection_links.select { |ccl| ccl.relation == 'collections' }
        end

        def save_collections(collections)
          content = fresh_content
          content.collections = collections
          content.save!
          content
        end

        test 'assigning ids, records or a mix of both builds rows in memory only' do
          content = fresh_content

          assert_no_changes -> { persisted_links(content) } do
            content.collections = [@first.id, @second]
          end

          assert_equal [@first.id, @second.id], content.collections.pluck(:id)
          assert link_rows(content).all?(&:new_record?)
          assert_predicate content, :collections_changed?
          assert_empty content.collections_was
        end

        test 'a single id, a record or a relation is accepted like an array' do
          content = fresh_content

          content.collections = @first.id

          assert_equal [@first.id], content.collections.pluck(:id)

          content.collections = @third

          assert_equal [@third.id], content.collections.pluck(:id)

          content.collections = DataCycleCore::Collection.by_ordered_values([@second.id, @first.id])

          assert_equal [@second.id, @first.id], content.collections.pluck(:id)
        end

        test 'save persists the rows at their position, reload reads them back in that order' do
          content = save_collections([@third, @first])

          assert_equal [[@third.id, 0], [@first.id, 1]], persisted_links(content)
          assert_not_predicate content, :collections_changed?
          assert_equal [[], [@third.id, @first.id]], content.saved_changes['collections']
          assert_equal [@third.id, @first.id], content.reload.collections.pluck(:id)
        end

        test 'the same ids in the same order are not a change' do
          content = save_collections([@first, @second])

          content.collections = [@first.id, @second]

          assert_not_predicate content, :collections_changed?
          assert_equal 2, link_rows(content).size, 'must not build duplicate rows'
        end

        test 'the same ids in another order are a change and rewrite order_a on save' do
          content = save_collections([@first, @second])

          content.collections = [@second, @first]

          assert_predicate content, :collections_changed?
          assert_equal 2, link_rows(content).size, 'must reorder the existing rows, not build new ones'

          content.save!

          assert_equal [[@second.id, 0], [@first.id, 1]], persisted_links(content)
          assert_equal [@second.id, @first.id], fresh_content.collections.pluck(:id)
        end

        test 'nil or [] marks the rows for destruction and deletes them on save' do
          [nil, []].each do |empty|
            content = save_collections([@first, @second])

            content.collections = empty

            assert_predicate content, :collections_changed?
            assert_empty content.collections
            assert link_rows(content).all?(&:marked_for_destruction?)
            assert_equal 2, persisted_links(content).size, 'must not delete before save'

            content.save!

            assert_empty persisted_links(content)
            assert_empty content.reload.collections
          end
        end

        test 'replacing part of the collections removes only the dropped rows' do
          content = save_collections([@first, @second])
          kept = link_rows(content).detect { |ccl| ccl.collection_id == @first.id }

          content.collections = [@first, @third]

          assert_not_predicate kept, :marked_for_destruction?

          content.save!

          assert_equal [[@first.id, 0], [@third.id, 1]], persisted_links(content)
          assert_equal kept.id, DataCycleCore::ContentCollectionLink.find_by(thing_id: content.id, collection_id: @first.id).id
        end

        test 'restore_collections! reverts the attribute and save persists the restored collections' do
          content = save_collections([@first])

          content.collections = [@second]
          content.restore_collections!

          assert_not_predicate content, :collections_changed?
          assert_equal [@first.id], content.collections.pluck(:id)

          content.save!

          assert_equal [[@first.id, 0]], persisted_links(content)
        end

        test 'a preloaded association answers the getter without a query' do
          save_collections([@second, @first])
          content = DataCycleCore::Thing.includes(content_collection_links: :collection).find(@content.id)

          assert_queries_count(0) do
            assert_equal [@second.id, @first.id], content.collections.pluck(:id)
          end
        end

        test 'a preloaded row marked for destruction is not part of the value' do
          save_collections([@first, @second])
          content = DataCycleCore::Thing.includes(content_collection_links: :collection).find(@content.id)
          link_rows(content).detect { |ccl| ccl.collection_id == @second.id }.mark_for_destruction

          assert_equal [@first.id], content.collections.pluck(:id)
        end

        test 'a found thing compares an assignment against its persisted rows in their order' do
          save_collections([@first, @second])

          content = fresh_content
          content.collections = [@first.id, @second.id]

          assert_not_predicate content, :collections_changed?

          content = fresh_content
          content.collections = [@second.id, @first.id]

          assert_predicate content, :collections_changed?
          assert_equal [@first.id, @second.id], content.collections_was
        end

        # AR's changes_applied replaces an attribute nobody assigned with its serialized value, so a
        # save that did not touch the collections must not leave the setter comparing against []
        test 'a save that did not assign collections does not hide the persisted rows' do
          save_collections([@first, @second])
          content = fresh_content
          content.save!

          content.collections = []

          assert_predicate content, :collections_changed?
          assert_equal [@first.id, @second.id], content.collections_was

          content.save!

          assert_empty persisted_links(content)
        end

        # upsert_content saves an embedded before it writes the embedded's data hash
        test 'set_data_hash of the parent clears the collections of an existing embedded' do
          parent = DataCycleCore::TestPreparations.create_content(template_name: 'Entity-With-Collection-And-Table', data_hash: {
            name: 'Collection Attributes Parent',
            embedded_module: [{ name: 'Collection Attributes Module', collections: [@first.id, @second.id] }]
          })
          embedded = parent.embedded_module.first

          assert parent.set_data_hash(data_hash: { embedded_module: [{ 'id' => embedded.id, 'name' => 'Collection Attributes Module', 'collections' => [] }] }, prevent_history: true, update_search_all: false)
          assert_empty persisted_links(embedded)
        end

        test 'uuids are compared in their canonical form' do
          content = save_collections([@first])

          content.collections = [@first.id.upcase]

          assert_not_predicate content, :collections_changed?
        end

        test 'anything but a collection or its uuid raises an ArgumentError' do
          assert_raises(ArgumentError) { fresh_content.collections = ['not-a-uuid'] }
        end

        test 'a row without order_a sorts last instead of failing' do
          save_collections([@first, @second])
          DataCycleCore::ContentCollectionLink.where(thing_id: @content.id, collection_id: @first.id).update_all(order_a: nil)
          content = fresh_content

          content.collections = [@second.id, @first.id]

          assert_not_predicate content, :collections_changed?
        end

        test 'an unsaved thing writes its collections with its first save' do
          thing = DataCycleCore::Thing.new(template_name: 'Entity-With-Collection-Link')
          thing.collections = [@second, @first]
          thing.save!

          assert_equal [[@second.id, 0], [@first.id, 1]], persisted_links(thing)
        end

        test 'set_data_hash writes collections through the attribute' do
          content = fresh_content

          assert content.set_data_hash(data_hash: { collections: [@third.id, @first.id] }, prevent_history: true, update_search_all: false)
          assert_equal [[@third.id, 0], [@first.id, 1]], persisted_links(content)
          assert_equal [@third.id, @first.id], fresh_content.collections.pluck(:id)
        end

        # Validators::Collection#check_reference_array compares the given ids with the resolved ones
        # only once at least one of them resolved, so a list of nothing but unknown ids passes
        # validation. DataHash#parse_collection_ids drops them: the property is cleared, and the save
        # does not fail on the collection_id foreign key.
        test 'set_data_hash with only unknown ids clears the property' do
          content = save_collections([@first])

          assert content.set_data_hash(data_hash: { collections: [SecureRandom.uuid] }, prevent_history: true, update_search_all: false)
          assert_empty persisted_links(content)
        end

        # set_data_hash snapshots the previous state into a history right before it writes,
        # so the newest history holds the collections of the first call
        test 'histories expose the getter backed by content_collection_link_histories' do
          content = fresh_content
          content.set_data_hash(data_hash: { collections: [@first.id] }, update_search_all: false)
          content.set_data_hash(data_hash: { collections: [@second.id] }, update_search_all: false)

          assert_equal [@first.id], content.histories.first.collections.pluck(:id)
        end
      end
    end
  end
end
