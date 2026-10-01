# frozen_string_literal: true

module DataCycleCore
  module Filter
    module Common
      module External
        def with_external_system
          reflect(
            @query.where.not(thing[:external_source_id].eq(nil))
          )
        end

        def not_with_external_system
          reflect(
            @query.where(thing[:external_source_id].eq(nil))
          )
        end

        def external_source(ids = nil)
          return self if ids.blank?

          ids = ids.clone
          includes_nil = Array.wrap(ids).delete('nil').present?
          where_clause = thing[:external_source_id].in(ids)
          where_clause = where_clause.or(thing[:external_source_id].eq(nil)) if includes_nil

          reflect(
            @query.where(where_clause)
          )
        end

        def not_external_source(ids = nil)
          return self if ids.blank?

          reflect(
            @query.where(thing[:external_source_id].not_in(ids).or(thing[:external_source_id].eq(nil)))
          )
        end

        def external_system(ids = nil, type = 'import')
          return self if ids.blank?
          return external_source(ids) if type == 'import'

          if type == 'all'
            reflect(
              @query.where(sync_exists(external_system_ids: ids)).or(
                @query.where(external_source_id: ids)
              )
            )
          else
            reflect(@query.where(sync_exists(external_system_ids: ids, sync_type: type)))
          end
        end

        def not_external_system(ids = nil, type = 'import')
          return self if ids.blank?
          return not_external_source(ids) if type == 'import'

          if type == 'all'
            reflect(
              @query
                .where.not(external_source_id: ids)
                .or(@query.where(external_source_id: nil))
                .where.not(sync_exists(external_system_ids: ids))
            )
          else
            reflect(@query.where.not(sync_exists(external_system_ids: ids, sync_type: type)))
          end
        end

        # Contents having an export sync that matches both selections at once, so that
        # {'status' => ['error', 'failure']} lists everything whose export failed. #external_system
        # with type 'export' answers only whether a content was exported at all, never with which
        # result.
        # @param value [Hash] 'status', a list and required, optionally narrowed by a list of
        #   'external_system_ids' (see #export_status_values for why the status carries the filter)
        def export_status(value = nil)
          statuses = export_status_values(value)
          return self if statuses.blank?

          reflect(@query.where(export_status_subquery(value, statuses:)))
        end

        # Contents exported to the selected systems, but to none of them with one of the selected
        # statuses - "exported to feratel, just not successfully". Deliberately not the plain
        # complement of #export_status: that also matches every content never exported at all, so
        # "enthält nicht / feratel / Erfolgreich" would bury the handful of failed exports under
        # everything that was never sent to feratel in the first place.
        def not_export_status(value = nil)
          statuses = export_status_values(value)
          return self if statuses.blank?

          reflect(@query.where(export_status_subquery(value)).where.not(export_status_subquery(value, statuses:)))
        end

        # Contents with an entry in their rendered +identifier+ (Content::Extensions::Api#external_syncs_as_property_values)
        # that meets every condition at once: {value: {equals: '5652'}, property_id: {equals: 'feratelwebcam'}}
        # leaves out a content carrying feratelwebcam:1 next to another system's 5652.
        #
        # An aggregate renders the entries of its members (Feature::Content::Aggregate#external_syncs_as_property_values),
        # but a match on one of them finds the member, not the aggregate.
        #
        # Unlike #sync_exists this selects through an uncorrelated IN: correlated, the two sources would take
        # an OR of two EXISTS, which Postgres cannot turn into a join and so probes for every row of things.
        # The IN over their UNION lets the indexes on external_key drive the lookup instead.
        #
        # @param conditions [Hash] :value and :property_id, each :equals and/or :like with comma-separated
        #   alternatives; :primary true keeps to the primary source, false to the external system syncs
        def identifier(conditions = nil)
          return self unless conditions.is_a?(::Hash)

          conditions = conditions.deep_symbolize_keys
          key = identifier_alternatives(conditions[:value])
          system = identifier_alternatives(conditions[:property_id])
          return self if key.blank? && system.blank? && conditions[:primary].nil?

          sources = []
          sources << primary_identifier_ids(key, system) unless conditions[:primary] == false
          sources << synced_identifier_ids(key, system) unless conditions[:primary] == true

          reflect(@query.where(thing[:id].in(Arel.sql(sources.map(&:to_sql).join(' UNION ')))))
        end

        private

        # The correlated EXISTS over external_system_syncs that #external_system, #not_external_system
        # and #export_status_subquery all need. The alternative, `things.id IN (subquery)`, plans worse
        # in some cases once a sort is in play - the random sort the dashboard offers in particular.
        #
        # @param external_system_ids [Array] blank leaves the system open, which #export_status needs
        #   for a status selected without a system
        # @param sync_type [String, nil] nil leaves the type open, which #external_system's 'all' mode
        #   needs to count a sync of any type
        # @param statuses [Array, nil] nil leaves the status open; [nil] matches a sync that never
        #   reported one, the sentinel #export_status_values produces
        # @return [Arel::Nodes::Exists]
        def sync_exists(external_system_ids:, sync_type: nil, statuses: nil)
          subquery = DataCycleCore::ExternalSystemSync.all
          subquery = subquery.where(external_system_id: external_system_ids) if external_system_ids.present?
          subquery = subquery.where(sync_type:) if sync_type.present?
          subquery = subquery.where(external_system_sync[:syncable_id].eq(thing[:id]))
          subquery = subquery.where(status: statuses) if statuses.present?

          subquery.select(1).arel.exists
        end

        # The value is a Hash by the time this runs: #export_status_values answers [] for anything
        # else, and both callers return on that before building a subquery.
        #
        # @param statuses [Array, nil] nil builds the "is exported to these systems" half alone,
        #   which #not_export_status needs as the population it then narrows
        # @return [Arel::Nodes::Exists]
        def export_status_subquery(value, statuses: nil)
          sync_exists(
            external_system_ids: Array.wrap(value['external_system_ids']).compact_blank,
            sync_type: 'export',
            statuses:
          )
        end

        # The statuses a value selects, and with that the whole filter: the systems only narrow it,
        # so a value selecting none asks exactly what #external_system with type 'export' already
        # answers. #export_status and #not_export_status both return self on [], and
        # DataCycleCore::StoredFilter.narrows_nothing? drops the filter from the form on the same
        # answer, so the dashboard shows no chip over a result it did not narrow.
        #
        # The drop asks this method rather than inspecting `v` itself because `v` reaches it as jsonb
        # from a stored filter or a hand-built url, not only as the Hash the form builds. A bare
        # ['error'] carries no 'status' key to find, and a status of `false` counts as present to
        # DataHashService.blank? while compact_blank discards it. A second, parallel check reads
        # either shape as a selection and keeps a filter the query never narrowed.
        #
        # 'nil' stands for a sync that never reported a result, mirroring the sentinel
        # #external_source accepts for a content without an external source. Rails turns the nil
        # element into `status IS NULL`, OR-ed with the IN list.
        def export_status_values(value)
          return [] unless value.is_a?(::Hash)

          Array.wrap(value['status']).compact_blank.map { |s| s == 'nil' ? nil : s }
        end

        module_function :export_status_values

        def primary_identifier_ids(key, system)
          DataCycleCore::Thing
            .joins(:external_source)
            .where(identifier_match(thing[:external_key], key))
            .where(identifier_match(external_system_table[:identifier], system))
            .select(:id)
        end

        # A sync without a key is left out, as Content::Extensions::Api#external_syncs_as_property_values
        # does not render it.
        def synced_identifier_ids(key, system)
          DataCycleCore::ExternalSystemSync
            .joins(:external_system)
            .where(syncable_type: DataCycleCore::Thing.name)
            .where.not(external_key: [nil, ''])
            .where(identifier_match(external_system_sync[:external_key], key))
            .where(identifier_match(external_system_table[:identifier], system))
            .select(:syncable_id)
        end

        # @return [Hash] :equals and :like as lists, without the ones that hold no value
        def identifier_alternatives(condition)
          return {} unless condition.is_a?(::Hash)

          condition
            .slice(:equals, :like)
            .transform_values { |v| v.to_s.split(',').map(&:strip).compact_blank }
            .compact_blank
        end

        # @return [Arel::Nodes::Node, nil] nil leaves the column open
        def identifier_match(column, alternatives)
          matches = []
          matches << column.in(alternatives[:equals]) if alternatives.key?(:equals)
          matches << alternatives[:like].map { |like| column.matches(like_pattern(like)) }.reduce(:or) if alternatives.key?(:like)
          matches.reduce(:and)
        end
      end
    end
  end
end
