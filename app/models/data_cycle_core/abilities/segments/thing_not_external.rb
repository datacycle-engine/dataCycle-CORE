# frozen_string_literal: true

module DataCycleCore
  module Abilities
    module Segments
      # #33550: "not external" for Things. A Thing's external origin is the is_primary
      # external_system_syncs row now (there is no things.external_source_id column), so this is
      # expressed as a SQL NOT EXISTS scope (used by accessible_by) plus an in-memory predicate
      # (used by can?), instead of the { external_source_id: nil } hash SubjectNotExternal still
      # uses for the classification models that keep the column.
      class ThingNotExternal < Base
        attr_reader :subject

        # @param subject [Array<Class>] the models the rule applies to, DataCycleCore::Thing if none
        def initialize(*subject)
          @subject = Array.wrap(subject).flatten.presence || [DataCycleCore::Thing]
        end

        # @return [String] the SQL condition for accessible_by
        def scope
          "NOT EXISTS (#{DataCycleCore::Thing.primary_external_origins_held.to_sql})"
        end

        # @param thing [DataCycleCore::Thing]
        # @return [Boolean] whether the thing has no primary external origin
        def include?(thing, *_args)
          thing.external_source_id.nil?
        end

        # @return [Proc] the CanCan rule block, applied by PermissionsList.add_abilities_for_user
        def to_proc
          ->(*args) { include?(*args) }
        end
      end
    end
  end
end
