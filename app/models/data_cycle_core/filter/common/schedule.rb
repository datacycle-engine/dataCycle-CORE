# frozen_string_literal: true

module DataCycleCore
  module Filter
    module Common
      # The filters over the schedules table: the dashboard's "Termine" filter, APIv4 filter[schedule]
      # and the offer periods. The date parsing they share with the validity filters stays in Common::Date.
      module Schedule
        # Filter things that have schedule occurrences overlapping the given date filter object.
        #
        # `attribute_key` supports the historical alias 'schedule' for backwards compatibility of APIv4 filter[attribute][schedule].
        def in_schedule(value = nil, _mode = nil, attribute_key = nil)
          return none if value.blank?

          attribute_key = 'event_schedule' if attribute_key == 'schedule'
          schedule_search(value, attribute_key)
        end

        # Builds an EXISTS subquery against the schedules table for the current thing.
        #
        # When `relation` is provided it restricts schedules to those relations (used for offers/offer_periods),
        # widened by their overlay siblings (event_schedule -> event_schedule_override, event_schedule_add).
        # By default it excludes relations listed in `schedule_filter_exceptions` to avoid matching auxiliary schedules that should not be exposed via filters.
        #
        # Only the effective schedule counts, the same one Utility::Virtual::Common#overlay renders:
        # an override replaces the original (and the add), an add extends it. A trigger maintains
        # schedules.overridden by that rule, see db/migrate/20261110141506_add_overridden_to_schedules.rb.
        def schedule_search(value, relation = [], include_all: false)
          from_node, to_node = arel_date_from_filter_object(value)

          return self if from_node.blank? && to_node.blank?

          subquery = DataCycleCore::Schedule.where(schedule[:thing_id].eq(thing[:id]))

          subquery = if relation.present?
                       subquery.where(relation: relations_with_overlays(relation))
                     elsif include_all
                       subquery
                     else
                       subquery.where.not(relation: DataCycleCore::Feature::AdvancedFilter.schedule_filter_exceptions)
                     end

          subquery = subquery
            .where(overlap(tstzrange(from_node, to_node), schedule[:occurrences]))
            .where(overridden: false)

          reflect(@query.where(subquery.select(1).arel.exists))
        end

        # `schedule_search` in offer-related schedules.
        def offer_period(value = nil, _mode = nil)
          return none if value.blank?

          schedule_search(value, ['offer_period_schedules', 'offers'])
        end

        private

        def relations_with_overlays(relations)
          postfixes = MasterData::Templates::Extensions::Overlay.allowed_postfixes_for_type('schedule')

          Array.wrap(relations).flat_map { |r| [r, *postfixes.map { |p| r + p }] }
        end
      end
    end
  end
end
