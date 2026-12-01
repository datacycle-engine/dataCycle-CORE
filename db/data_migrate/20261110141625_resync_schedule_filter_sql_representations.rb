# frozen_string_literal: true

# [#48325] Filter::Common::Schedule#schedule_search now resolves schedule overlays, but a named stored
# filter's stored_filter_<uuid>() function keeps the SQL of its last save
# (StoredFilter#sync_sql_representation!), so without this the four V-Cloud endpoint filters
# ("Standardendpunkt Event-Widget", ...) would keep running the overlay-blind query until someone
# saves them.
#
# Matched on `parameters::text`, as 20260908120000_rename_classification_filters_to_concept_filters
# does: a `union` filter nests its filters inside its own `v`, and jsonb renders the key canonically as
# `"t": "in_schedule"` (`"t": "not_in_schedule"` for the negation), so one needle reaches every depth.
# A `union_filter_ids` filter inlines the SQL of the filters it names, so every filter reaching a
# schedule filter that way is rebuilt as well, through unnamed ones in between (27 on the VTG copy).
class ResyncScheduleFilterSqlRepresentations < ActiveRecord::Migration[8.1]
  SCHEDULE_FILTER_NEEDLES = ['%in_schedule"%', '%offer_period"%'].freeze

  def up
    ids = with_union_filters(schedule_filter_ids)
    scope = DataCycleCore::StoredFilter.where(id: ids).where.not(name: nil)

    say_with_time "rebuilding #{scope.count} SQL representation(s)" do
      scope.find_each(&:sync_sql_representation!)
    end
  end

  def down
    # The representation always mirrors the current filter code, so there is nothing to restore.
  end

  private

  def schedule_filter_ids
    DataCycleCore::StoredFilter
      .where(SCHEDULE_FILTER_NEEDLES.map { 'parameters::text LIKE ?' }.join(' OR '), *SCHEDULE_FILTER_NEEDLES)
      .pluck(:id)
  end

  def with_union_filters(ids)
    union_filters = DataCycleCore::StoredFilter
      .where('parameters::text LIKE ?', '%union_filter_ids"%')
      .pluck(:id, Arel.sql('parameters::text AS parameters_text'))
    found = ids.to_set

    loop do
      added = union_filters.filter_map { |id, parameters| id if found.exclude?(id) && found.any? { |f| parameters.include?(f) } }
      return found.to_a if added.empty?

      found.merge(added)
    end
  end
end
