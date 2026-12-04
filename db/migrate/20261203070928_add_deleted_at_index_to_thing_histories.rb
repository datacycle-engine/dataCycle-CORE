# frozen_string_literal: true

# Redmine #53776: the deleted endpoints page through Thing::History.deleted_contents, newest first,
# and count it. Without an index each page read all of thing_histories (38 GB on RPT, 6 s per page
# plus 3 s for the count). Partial, so it holds only those rows (4 of 62 million on RPT): the planner
# uses it only while that scope implies its predicate.
class AddDeletedAtIndexToThingHistories < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  INDEX = 'index_thing_histories_on_deleted_at'

  def up
    add_index_concurrently :thing_histories, :deleted_at, where: "deleted_at IS NOT NULL AND content_type <> 'embedded'", name: INDEX
  end

  def down
    remove_index_concurrently :thing_histories, name: INDEX
  end
end
