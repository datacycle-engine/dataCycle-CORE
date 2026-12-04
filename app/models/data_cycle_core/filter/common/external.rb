# frozen_string_literal: true

module DataCycleCore
  module Filter
    module Common
      module External
        # #33550: a Thing's primary external origin is the is_primary external_system_syncs row now
        # (no things.external_source_id column). "external source" filters therefore test for the
        # existence of that primary sync; the 'all'/typed filters already tested the sync table and
        # no longer need their extra column arm, the primary origin being one of those sync rows.
        def with_external_system
          reflect(@query.where(primary_sync_exists))
        end

        def not_with_external_system
          reflect(@query.where.not(primary_sync_exists))
        end

        # @param ids [Array<String>, String] external system ids and/or identifiers (see #external_system_ids_for);
        #   'nil' adds the contents without an external source, as one anti-join (see
        #   Content::ExternalPrimarySync::ClassMethods#with_primary_external_origin_matching)
        def external_source(ids = nil)
          return self if ids.blank?

          ids = Array.wrap(ids)
          system_ids = external_system_ids_for(ids - ['nil'])
          return reflect(@query.where(external_source_id: [nil, *system_ids])) if ids.include?('nil')

          reflect(@query.where(primary_sync_exists(system_ids)))
        end

        # Without 'nil' a content without an external source stays in, as it has no primary sync to
        # match. 'nil' drops exactly those, so ['nil'] keeps the imported contents only.
        #
        # @param ids [Array<String>, String] as for #external_source
        def not_external_source(ids = nil)
          return self if ids.blank?

          ids = Array.wrap(ids)
          scope = @query.where.not(primary_sync_exists(external_system_ids_for(ids - ['nil'])))
          scope = scope.where(primary_sync_exists) if ids.include?('nil')

          reflect(scope)
        end

        # @param ids [Array<String>, String] external system ids and/or identifiers (see #external_system_ids_for)
        # @param type [String] 'import' filters by external source (see #external_source), 'all' by external
        #   source or a sync of any type, any other value by a sync of that type
        def external_system(ids = nil, type = 'import')
          return self if ids.blank?
          return external_source(ids) if type == 'import'

          system_ids = external_system_ids_for(ids)

          if type == 'all'
            reflect(@query.where(sync_exists(external_system_ids: system_ids)))
          else
            reflect(@query.where(sync_exists(external_system_ids: system_ids, sync_type: type)))
          end
        end

        # @param ids [Array<String>, String] as for #external_system
        # @param type [String] as for #external_system
        def not_external_system(ids = nil, type = 'import')
          return self if ids.blank?
          return not_external_source(ids) if type == 'import'

          system_ids = external_system_ids_for(ids)

          if type == 'all'
            reflect(@query.where.not(sync_exists(external_system_ids: system_ids)))
          else
            reflect(@query.where.not(sync_exists(external_system_ids: system_ids, sync_type: type)))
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
        # Unlike #sync_exists this selects through an uncorrelated IN, so the indexes on external_key drive
        # the lookup rather than a probe for every row of things.
        #
        # @param conditions [Hash] :value and :property_id, each :equals and/or :like with comma-separated
        #   alternatives; :primary true keeps to the primary source, false to the other external system syncs
        def identifier(conditions = nil)
          return self unless conditions.is_a?(::Hash)

          conditions = conditions.deep_symbolize_keys
          key = identifier_alternatives(conditions[:value])
          system = identifier_alternatives(conditions[:property_id])
          return self if key.blank? && system.blank? && conditions[:primary].nil?

          reflect(@query.where(thing[:id].in(identifier_sync_ids(key, system, conditions[:primary]).arel)))
        end

        private

        # The correlated EXISTS over external_system_syncs that #external_system, #not_external_system
        # and #export_status_subquery all need. The alternative, `things.id IN (subquery)`, plans worse
        # in some cases once a sort is in play - the random sort the dashboard offers in particular.
        #
        # @param external_system_ids [Array, nil] nil leaves the system open, which #export_status needs
        #   for a status selected without a system; [] matches no system, which is what an identifier
        #   unknown to #external_system_ids_for resolves to
        # @param sync_type [String, nil] nil leaves the type open, which #external_system's 'all' mode
        #   needs to count a sync of any type
        # @param statuses [Array, nil] nil leaves the status open; [nil] matches a sync that never
        #   reported one, the sentinel #export_status_values produces
        # @return [Arel::Nodes::Exists]
        def sync_exists(external_system_ids:, sync_type: nil, statuses: nil)
          subquery = DataCycleCore::ExternalSystemSync.all
          subquery = subquery.where(external_system_id: external_system_ids) unless external_system_ids.nil?
          subquery = subquery.where(sync_type:) if sync_type.present?
          subquery = subquery.where(external_system_sync[:syncable_id].eq(thing[:id]))
          subquery = subquery.where(status: statuses) if statuses.present?

          subquery.select(1).arel.exists
        end

        # The Thing's primary external origin, optionally narrowed to a set of external systems -
        # what the former things.external_source_id column answered.
        # @param ids [Array, nil] as external_system_ids of #sync_exists
        # @return [Arel::Nodes::Exists]
        def primary_sync_exists(ids = nil)
          origins = DataCycleCore::ExternalSystemSync.primary
          origins = origins.where(external_system_id: ids) unless ids.nil?
          DataCycleCore::Thing.primary_external_origins_held(origins).arel.exists
        end

        # Templates shared across instances name a system by its identifier ('eyebase'), as its id
        # differs on every instance (#52991). A uuid passes through without a lookup, so a filter
        # naming one selects what it always did. An identifier no system here carries resolves to no
        # id, so ['unknown'] selects nothing rather than leaving the filter open. external_systems.identifier
        # carries no unique index, so an identifier several systems share selects all of them.
        #
        # @param ids_or_system_identifiers [Array<String>, String] external system ids and/or identifiers
        # @return [Array<String>] external system ids
        def external_system_ids_for(ids_or_system_identifiers)
          ids, system_identifiers = Array.wrap(ids_or_system_identifiers).partition { |value| value.to_s.uuid? }
          return ids if system_identifiers.empty?

          ids + DataCycleCore::ExternalSystem.where(identifier: system_identifiers).pluck(:id)
        end

        # The value is a Hash by the time this runs: #export_status_values answers [] for anything
        # else, and both callers return on that before building a subquery.
        #
        # @param statuses [Array, nil] nil builds the "is exported to these systems" half alone,
        #   which #not_export_status needs as the population it then narrows
        # @return [Arel::Nodes::Exists]
        def export_status_subquery(value, statuses: nil)
          sync_exists(
            external_system_ids: Array.wrap(value['external_system_ids']).compact_blank.presence,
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

        # A sync without a key is left out unless it holds the primary origin, as
        # Content::Extensions::Api#external_syncs_as_property_values renders only that one.
        #
        # @param primary [Boolean, nil] nil matches the primary origin and the other syncs alike
        def identifier_sync_ids(key, system, primary)
          keyed = external_system_sync[:external_key].not_eq(nil).and(external_system_sync[:external_key].not_eq(''))
          syncs = DataCycleCore::ExternalSystemSync
            .joins(:external_system)
            .where(syncable_type: DataCycleCore::Thing.name)
            .where(external_system_sync[:is_primary].eq(true).or(keyed))
            .where(identifier_match(external_system_sync[:external_key], key))
            .where(identifier_match(external_system_table[:identifier], system))
          syncs = syncs.where(is_primary: primary) unless primary.nil?
          syncs.select(:syncable_id)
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
