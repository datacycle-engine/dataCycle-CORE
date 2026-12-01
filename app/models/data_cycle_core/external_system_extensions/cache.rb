# frozen_string_literal: true

module DataCycleCore
  module ExternalSystemExtensions
    # The set of external systems is small and effectively static, but imports resolve them for
    # every content record (by id via the belongs_to, and by name/identifier when attaching sync
    # data). Cache the whole set indexed both ways to avoid a query per record. Invalidated on any
    # write; ExternalSystem is only ever created/updated through model callbacks (no bulk upserts).
    module Cache
      extend ActiveSupport::Concern

      included do
        after_commit { DataCycleCore::ExternalSystem.reset_cache! }
      end

      class_methods do
        # every external system of this instance, indexed by id and by name/identifier, built once
        # per process and kept until #reset_cache!
        #
        # @return [Hash{Symbol => Hash}] frozen
        def cached_index
          @cached_index ||= begin
            systems = unscoped.to_a
            {
              by_id: systems.index_by(&:id).freeze,
              by_key: systems.index_by(&:identifier).merge(systems.index_by(&:name)).freeze,
              current_instance_identifiers: systems.flat_map { |system| declared_instance_identifiers(system) }.uniq.freeze
            }.freeze
          end
        end

        # @param id [String, nil] an external system's id
        # @return [DataCycleCore::ExternalSystem, nil] nil for a blank id or one the cache does not know
        def cached_by_id(id)
          return if id.blank?

          cached_index[:by_id][id]
        end

        # Hash of { identifier/name => ExternalSystem } across all systems (name wins on collision,
        # matching the previous by_names_or_identifiers.index_by(&:identifier).merge(index_by(&:name))).
        def cached_by_key
          cached_index[:by_key]
        end

        # the names other instances give this one, as the import options of its systems declare them
        # (current_instance_identifiers): e.g. VTG's import from the BVT instance declares
        # v-cloud-vorarlberg, BVT's name for VTG. Each import reads only its own system's declaration
        # (Generic::Common::ImportFunctionsDataHelper#self_primary?); this collects them all. A process
        # sees a changed declaration once it restarts, as with the rest of this cache.
        #
        # @return [Array<String>]
        def current_instance_identifiers
          cached_index[:current_instance_identifiers]
        end

        # drops this process's cache, which the next read rebuilds from the database
        def reset_cache!
          @cached_index = nil
        end

        private

        # the current_instance_identifiers that a system's default_options declare, at the root or
        # for imports: the one place every importer reads them from, as Generic::ImportObject#step_config
        # merges them under each step's own config. A malformed row declares none, so that one row
        # cannot break the cache every import reads.
        #
        # @param system [DataCycleCore::ExternalSystem]
        # @return [Array<String>]
        def declared_instance_identifiers(system)
          options = system[:default_options]
          return [] unless options.is_a?(Hash) && (options['import'].nil? || options['import'].is_a?(Hash))

          Array.wrap(system.default_options(:import)['current_instance_identifiers']).map(&:to_s)
        end
      end
    end
  end
end
