# frozen_string_literal: true

# Redmine #53776: foreign keys without an index that leads with their column. Deleting a referenced
# row looks the key up, and without an index that reads the whole table: deleting a thing read every
# stored_filter_caches row, 39 billion rows read on bayern-cloud. ForeignKeyIndexesTest names the
# foreign keys left without one.
class AddForeignKeyIndexes < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  FOREIGN_KEYS = {
    stored_filter_caches: [:thing_id],
    collections: [:linked_stored_filter_id],
    content_collection_link_histories: [:collection_id],
    content_collection_links: [:collection_id],
    collection_concept_scheme_links: [:concept_scheme_id],
    collection_shares: [:user_id, :user_group_id, :role_id],
    data_links: [:creator_id, :receiver_id],
    thing_history_links: [:thing_history_id]
  }.freeze

  def up
    FOREIGN_KEYS.each do |table, columns|
      columns.each { |column| add_index_concurrently table, column }
    end
  end

  def down
    FOREIGN_KEYS.each do |table, columns|
      columns.each { |column| remove_index_concurrently table, column }
    end
  end
end
