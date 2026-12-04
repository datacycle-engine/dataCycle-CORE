# frozen_string_literal: true

module DataCycleCore
  module Content
    # #33550: a Thing's primary external origin - which external system it was imported from,
    # plus the key it has there - lives in a single external_system_syncs row flagged is_primary,
    # replacing the former things.external_source_id / external_key columns.
    #
    # This concern keeps the historical `external_source_id` / `external_key` / `external_source`
    # API on Thing, backed by that primary sync. Setters only stash their value; a single reconcile
    # pass (on validation and save) then creates, updates or removes the primary sync, so the two
    # attributes can be assigned independently and in any order - exactly as the columns used to
    # behave (e.g. the importer sets external_source_id first and external_key later).
    #
    # Prepended (see Thing) so these accessors define the names outright - there is no ActiveRecord
    # column accessor behind them once the columns are dropped.
    module ExternalPrimarySync
      # The two names are queryable as if they were still columns - see RelationExtension - so most
      # callers need none of this; these are for the places that read better naming the intent.
      module ClassMethods
        # Things whose primary external origin is the given external system, optionally narrowed to a
        # specific external_key (or array of keys).
        #
        # A nil system answers none, exactly as `where(external_source_id: nil, external_key: k)`
        # did: a sync always carries a system, so no origin can match one. It must not widen to
        # every origin - ContentHelper#find_or_create_content passes the system straight through and
        # would otherwise match an arbitrary imported content and write the new data onto it.
        def with_primary_external_origin(external_system_id, external_key = nil)
          return none if external_system_id.nil?

          constraints = { external_source_id: external_system_id }
          constraints[:external_key] = external_key unless external_key.nil?

          with_primary_external_origin_matching(constraints)
        end

        # Things with a primary external origin, whichever system it is. Replaces
        # `Thing.where.not(external_source_id: nil)`.
        def with_any_primary_external_origin
          with_primary_external_origin_matching({})
        end

        # Things without any primary external origin (i.e. purely internal content). Replaces
        # `Thing.where(external_source_id: nil)`.
        def without_primary_external_origin
          where.not(primary_external_origins_held.arel.exists)
        end

        # The one place that turns a constraint on the two names into a scope. A name the caller
        # leaves out leaves that half open, so {} is "has an origin at all". nil, alone or in a list,
        # keeps its column meaning: a content without an origin held nil under both names, so it
        # matches when every name given allows nil - `where(external_source_id: [nil, id])` is the
        # contents made in the editor plus those of that system. A nil system with a key matches
        # nothing: a key cannot be stored without a system, and read as "no origin" it would hand
        # `find_by(external_source_id: nil, external_key: k)` an arbitrary content to write onto.
        #
        # The nil forms compile to one correlated NOT EXISTS, an anti-join for Postgres. A `NOT IN`
        # over the primary syncs is hashed only while they fit into work_mem and otherwise scanned per
        # content (RLP, 5.45M imported contents: not 20 rows in 30 s), and "a matching origin or none"
        # as `EXISTS OR NOT EXISTS` probes twice per content (11.8 s against 1.5 s for a full scan).
        #
        # @param constraints [Hash] :external_source_id and/or :external_key, each a value or a list
        # @return [ActiveRecord::Relation]
        def with_primary_external_origin_matching(constraints)
          conditions = constraints.transform_keys(external_source_id: :external_system_id)
          primary_origins = DataCycleCore::ExternalSystemSync.primary
          return where(id: primary_origins.where(conditions).select(:syncable_id)) unless constraints.present? && constraints.values.all? { |value| allows_nil?(value) }

          # a content holds one primary origin at most (index_ess_on_syncable_primary), so "a matching one or none" is "none that does not match"
          where.not(primary_external_origins_held(primary_origins.where.not(conditions)).arel.exists)
        end

        # The one correlation between a Thing and its primary origin, for an EXISTS or NOT EXISTS: those
        # of origins that the Thing of the enclosing query holds. The filters (Filter::Common::External)
        # and the destroy rule (Abilities::Segments::ThingNotExternal) build on it as well.
        # @param origins [ActiveRecord::Relation] primary external_system_syncs, all of them by default
        # @return [ActiveRecord::Relation] SELECT 1 from those of origins whose syncable_id is things.id
        def primary_external_origins_held(origins = DataCycleCore::ExternalSystemSync.primary)
          origins.where(DataCycleCore::ExternalSystemSync.arel_table[:syncable_id].eq(arel_table[:id])).select(1)
        end

        private

        def allows_nil?(value)
          value.nil? || (value.is_a?(::Array) && value.include?(nil))
        end
      end

      # #33550: keeps `Thing.find_by(external_source_id:, external_key:)` and `Thing.where(...)`
      # working although neither name is a column any more - the constraint is answered from the
      # primary external_system_syncs row instead. It is prepended to Thing's relation classes (see
      # .prepended), so every Thing relation answers them, `unscoped` included. Through
      # `default_scope { i18n.extending(...) }`, as Mobility reaches the thing_translations attributes,
      # every relation Thing builds paid for the extended module: 131 µs against 87 µs for five steps.
      #
      # Only the two names as keys of a Hash handed to `where` are covered, and with them find_by and
      # find_or_create_by. Every other form still names the missing column and raises - `where.not`,
      # `pluck`/`pick`, string conditions like `where('external_key ILIKE ?', ...)`,
      # `exists?(external_key: k)` (built through `where!`) - which is the honest answer,
      # since none of them has a single obvious reading here. Two forms raise as well although they
      # have one: `where(external_source: system)`, whose former association name AR reads as a
      # column things.external_source, and `things: { external_key: k }` through another model's
      # join (`Image.joins(:thing)`), which that model's relation builds without this extension.
      # `where(external_key: k).first_or_create` raises nothing but creates without the origin: the
      # constraint is an `id IN (...)`, which the create scope cannot read.
      module RelationExtension
        ORIGIN_KEYS = [:external_source_id, :external_key].freeze

        # Answers the two names among the keys of a Hash condition from the primary sync and hands
        # everything else to ActiveRecord unchanged, the call without arguments (`where.not`) as well:
        # Rails 8.1's where has no `:chain` default to pass on.
        # @param args [Array] the condition as ActiveRecord::QueryMethods#where takes it
        # @return [ActiveRecord::Relation, ActiveRecord::QueryMethods::WhereChain]
        def where(*args)
          opts, *rest = args
          return super unless opts.is_a?(::Hash)

          attributes = opts.symbolize_keys
          constraints = attributes.slice(*ORIGIN_KEYS)
          return super if constraints.empty?

          remainder = attributes.except(*ORIGIN_KEYS)
          scope = remainder.empty? ? self : super(remainder, *rest)

          scope.with_primary_external_origin_matching(constraints)
        end
      end

      # Adds ClassMethods and RelationExtension to Thing and hooks the reconcile and the switch into
      # its saves.
      # @param base [Class] DataCycleCore::Thing
      def self.prepended(base)
        base.extend(ClassMethods)
        [ActiveRecord::Relation, ActiveRecord::AssociationRelation].each { |relation| base.relation_delegate_class(relation).prepend(RelationExtension) }

        # before_validation covers normal saves (the built sync is validated with its parent);
        # before_save additionally covers save(validate: false). It is a cheap no-op unless a setter
        # was called, and clears its pending state, so it runs at most once per assignment.
        base.before_validation :reconcile_primary_external_system_sync!
        base.before_save :reconcile_primary_external_system_sync!
        # runs after reconcile (which may have built the new primary) and before autosave, so a staged
        # primary-origin switch is persisted collision-free and in a safe order (see the method).
        base.before_save :finalize_primary_external_system_switch!
      end

      # The external_system_syncs row carrying the primary origin - including a freshly built or
      # in-memory-mutated one. Uses `detect` (which loads the association) rather than a fresh
      # `.primary.first` query, so switch/demote/change operations mutate the very object the
      # reconcile hook and autosave then persist.
      def primary_external_system_sync
        external_system_syncs.detect { |sync| sync.is_primary? && !sync.marked_for_destruction? }
      end

      # @return [String, nil] the external system of the primary origin, or the one assigned for the next save
      def external_source_id
        return @primary_external_source_id if defined?(@primary_external_source_id)

        primary_external_system_sync&.external_system_id
      end

      # @return [String, nil] the key of the primary origin, or the one assigned for the next save
      def external_key
        return @primary_external_key if defined?(@primary_external_key)

        primary_external_system_sync&.external_key
      end

      # @return [DataCycleCore::ExternalSystem, nil] the external system of the primary origin
      def external_source
        DataCycleCore::ExternalSystem.cached_by_id(external_source_id) if external_source_id.present?
      end

      # Assigns the external system of the primary origin for the next save, which a blank value
      # removes (see #reconcile_primary_external_system_sync!).
      # @param value [String, nil] an external system id
      def external_source_id=(value)
        @primary_external_source_id = value.presence
      end

      # Assigns the key of the primary origin for the next save.
      # @param value [String, nil]
      def external_key=(value)
        @primary_external_key = value.presence
      end

      # @param external_system [DataCycleCore::ExternalSystem, nil] see #external_source_id=
      def external_source=(external_system)
        self.external_source_id = external_system&.id
      end

      # True when a primary-origin switch (change_primary_system, or any in-memory is_primary flip) is
      # staged but not yet persisted. The importer uses this to flush the switch inside its content-save
      # transaction even when the payload itself is unchanged (see ImportFunctionsDataHelper#create_or_update_content).
      def primary_external_origin_switch_pending?
        primary_external_origin_pending? || (external_system_syncs.loaded? && external_system_syncs.any?(&:is_primary_changed?))
      end

      private

      def primary_external_origin_pending?
        defined?(@primary_external_source_id) || defined?(@primary_external_key)
      end

      # Turns the stashed external_source_id / external_key assignments into the single primary
      # sync: build / update it, or remove it when the origin is cleared. Autosave (has_many
      # :external_system_syncs, autosave: true) then persists or destroys it with the Thing.
      def reconcile_primary_external_system_sync!
        return unless primary_external_origin_pending?

        sync = primary_external_system_sync
        target_system_id = defined?(@primary_external_source_id) ? @primary_external_source_id : sync&.external_system_id
        target_key = defined?(@primary_external_key) ? @primary_external_key : sync&.external_key

        if target_system_id.blank?
          # a Thing with no external system is local: no primary sync (mirrors external_source_id = nil)
          sync&.mark_for_destruction
        elsif sync
          sync.assign_attributes(external_system_id: target_system_id, external_key: target_key, sync_type: DataCycleCore::ExternalSystemSync::PRIMARY_SYNC_TYPE, is_primary: true)
          sync.status ||= 'success'
        else
          external_system_syncs.build(external_system_id: target_system_id, external_key: target_key, sync_type: DataCycleCore::ExternalSystemSync::PRIMARY_SYNC_TYPE, is_primary: true, status: 'success')
        end

        remove_instance_variable(:@primary_external_source_id) if defined?(@primary_external_source_id)
        remove_instance_variable(:@primary_external_key) if defined?(@primary_external_key)
      end

      # #33550: persist a staged primary-origin switch in a collision-free order. Runs after
      # #reconcile_primary_external_system_sync! (which may have built the new primary) and before
      # autosave, inside the content-save transaction, so the whole switch is atomic with the content -
      # a rollback reverts it too. It:
      #   - drops redundant same-Thing syncs the sync_type change would otherwise collide with on
      #     index_external_system_syncs_on_unique_attributes, and
      #   - writes the demote(s) before the promote so the partial unique index
      #     index_ess_on_syncable_primary never sees two primaries mid-flush.
      # No-op unless an existing primary is being demoted or an existing sync promoted; a plain new
      # origin (nothing demoted, only a freshly built primary) is left to the normal autosave path,
      # which sets syncable_id only after the parent row exists.
      def finalize_primary_external_system_switch!
        return unless external_system_syncs.loaded?

        demoted = external_system_syncs.select { |s| s.persisted? && s.is_primary_changed? && !s.is_primary? }
        promoted = external_system_syncs.detect { |s| s.is_primary_changed? && s.is_primary? }
        return if demoted.empty? && !promoted&.persisted?

        # the syncs already carry their new sync_type in-memory (assigned by change_primary_system), so
        # pass it explicitly - the eager callers below drop before assigning and pass a literal instead.
        demoted.each do |sync|
          drop_conflicting_switch_syncs(sync, sync.sync_type)
          sync.save!
        end

        return if promoted.nil?

        drop_conflicting_switch_syncs(promoted, promoted.sync_type)
        promoted.save!
      end

      # Delete this Thing's other external_system_syncs sharing (external_system_id, external_key,
      # sync_type) with sync - which would collide with index_external_system_syncs_on_unique_attributes
      # once sync is saved with that sync_type. Direct delete: a redundant duplicate/import of the same
      # external identity carries no state worth keeping (the reviewer's merge suggestion for #33550 #2).
      def drop_conflicting_switch_syncs(sync, sync_type)
        DataCycleCore::ExternalSystemSync
          .where(syncable_type: 'DataCycleCore::Thing', syncable_id: id, external_system_id: sync.external_system_id, external_key: sync.external_key, sync_type:)
          .where.not(id: sync.id)
          .delete_all
      end
    end
  end
end
