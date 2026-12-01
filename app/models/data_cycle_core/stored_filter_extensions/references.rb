# frozen_string_literal: true

module DataCycleCore
  module StoredFilterExtensions
    # What a stored filter references - other collections by id, and concepts - and the checks built
    # on it: a filter may not reference itself, and deleting a concept or a concept scheme warns about
    # the saved searches using it.
    module References
      extend ActiveSupport::Concern

      # Filter parameter types whose value (`v`) references other stored filters by id. Following these
      # references back to the filter itself (directly or transitively) makes it resolve to itself, which
      # cannot be executed (infinite recursion), so such filters are rejected (see #self_referential?).
      SELF_REFERENCE_FILTER_TYPES = [
        'related_to', 'not_related_to',
        'relation_filter', 'not_relation_filter', 'relation_filter_inv', 'not_relation_filter_inv',
        'filter_ids', 'not_filter_ids',
        'union_filter_ids', 'not_union_filter_ids'
      ].freeze
      # Filter parameter types whose value references a collection the result depends on: the stored
      # filters above plus watch lists, which carry no parameters and so cannot reference back.
      COLLECTION_REFERENCE_FILTER_TYPES = (SELF_REFERENCE_FILTER_TYPES + ['watch_list_ids', 'not_watch_list_ids']).freeze
      # Filter parameter types related to classifications (used by .used_by_classification to find the
      # stored filters affected by a classification). Derived from Filter::Common::Classification's public
      # methods instead of duplicated by hand, so a newly added classification filter type is picked up
      # automatically instead of silently missing from the classification-usage check.
      CLASSIFICATION_FILTER_TYPES = DataCycleCore::Filter::Common::Classification.instance_methods(false).map(&:to_s).sort.freeze

      included do
        # Only validate when the parameters actually changed: a self-reference can only live in
        # `parameters`, so re-scanning on unrelated updates (e.g. a name change) would needlessly cost
        # performance on every stored-filter save.
        validate :must_not_reference_itself, if: :parameters_changed?
      end

      class_methods do
        # The stored-filter ids referenced by the given `parameters` array via relation/filter_ids types.
        # `v` holds id string(s) for these types; non-string entries (e.g. nested hashes) are ignored.
        # A `union` filter's `v` holds complete parameters (a hash or an array per branch), whose references
        # are the filter's own - see Type::StoredFilter::Parameters.union_branches.
        def referenced_stored_filter_ids(parameters, types: SELF_REFERENCE_FILTER_TYPES)
          Array.wrap(parameters).flat_map { |filter|
            next [] unless filter.is_a?(::Hash)
            next referenced_stored_filter_ids(DataCycleCore::Type::StoredFilter::Parameters.union_branches(filter['v']).flatten, types:) if filter['t'] == 'union'
            next [] unless filter['t'].in?(types)

            Array.wrap(filter['v']).grep(String)
          }.uniq
        end

        # Every named stored filter that uses the given concept id or concept_scheme
        # id as a filter criterion - directly, or indirectly through another stored filter that includes
        # it (see SELF_REFERENCE_FILTER_TYPES).
        #
        # The whole affected subtree is included: for a concept, its descendants (a subtree
        # filter on a parent also matches content in its children, and deleting a classification deletes
        # its descendants too); for a concept_scheme, every alias in that tree (deleting the
        # tree deletes them all). So a saved search referencing any of those is reported as well.
        #
        # Returns a Hash of StoredFilter => direct (Boolean): true if the filter references one of the ids
        # itself, false if it only does so through a nested filter.
        #
        # Perf (#43524): matching cannot be done with one `ILIKE ANY (ARRAY[<id + descendants>])` per id -
        # a classification can have thousands of descendants and EXPLAIN ANALYZE showed Postgres abandons
        # the trigram index once the pattern list gets that large, falling back to a sequential scan (18s+).
        # CLASSIFICATION_FILTER_TYPES and SELF_REFERENCE_FILTER_TYPES are small, fixed sets of type names,
        # so instead the candidate filters (those using a classification / a nested-filter reference) are
        # each fetched once via those few, index-friendly patterns and matched/traversed in memory.
        def used_by_classification(id)
          return {} if id.blank?

          # Array#intersect? requires an Array argument - classification_usage_target_ids returns a Set.
          target_ids = classification_usage_target_ids(id).to_a

          classification_patterns = CLASSIFICATION_FILTER_TYPES.map { |type| %(%"t": "#{type}"%) }
          direct_ids = where('parameters::TEXT ILIKE ANY (ARRAY[?])', classification_patterns)
            .pluck(:id, :parameters)
            .filter_map { |filter_id, parameters| filter_id if Array.wrap(parameters).any? { |f| f.is_a?(::Hash) && Array.wrap(f['v']).intersect?(target_ids) } }

          connector_patterns = SELF_REFERENCE_FILTER_TYPES.map { |type| %(%"t": "#{type}"%) }
          reference_graph = where('parameters::TEXT ILIKE ANY (ARRAY[?])', connector_patterns)
            .pluck(:id, :parameters)
            .to_h { |filter_id, parameters| [filter_id, referenced_stored_filter_ids(parameters)] }

          found_ids = direct_ids.to_set
          frontier = direct_ids

          until frontier.empty?
            next_level = reference_graph.filter_map { |filter_id, referenced_ids| filter_id if found_ids.exclude?(filter_id) && referenced_ids.intersect?(frontier) }
            break if next_level.empty?

            found_ids.merge(next_level)
            frontier = next_level
          end

          return {} if found_ids.empty?

          direct_set = direct_ids.to_set
          where(id: found_ids.to_a).named.index_with { |filter| direct_set.include?(filter.id) }
        end

        # The concept or concept_scheme behind a .used_by_classification id, or
        # nil if it no longer exists. Shared by classification_usage_target_ids below and the
        # classification-usage chip on the saved-searches page (see StoredFiltersController#saved_searches).
        def classification_usage_record(id)
          DataCycleCore::Concept.where(id:).first || DataCycleCore::ConceptScheme.where(id:).first
        end

        # The set of ids whose usage counts as "using" the given classification: the id itself plus the
        # whole subtree it owns. For a concept that is its descendant alias ids; for a
        # concept_scheme it is every alias id in that tree. An unknown id resolves to itself.
        def classification_usage_target_ids(id)
          case (record = classification_usage_record(id))
          when DataCycleCore::Concept
            [id] + record.descendants.ids
          when DataCycleCore::ConceptScheme
            [id] + record.concepts.ids
          else
            [id]
          end.to_set
        end
      end

      # Whether this filter references itself, directly or transitively: following its relation/filter_ids
      # references (and theirs, and so on) leads back to this filter. Such a filter resolves to itself and
      # cannot be executed (infinite recursion).
      #
      # Returns false for an unsaved record (no id yet - the database assigns the uuid on insert), so a
      # fresh create cannot be flagged. This is harmless: a filter can only reference an id that already
      # exists, so the condition is reached by *updating* a filter to point at its own id (or into a
      # cycle), never by a plain create. The validation is gated on `parameters_changed?`, so unrelated
      # saves (e.g. a name change) skip it entirely.
      def self_referential?
        return false if id.blank? || parameters.blank?

        referenced_ids_nested(types: SELF_REFERENCE_FILTER_TYPES).include?(id)
      end

      # The ids referenced by this filter's +types+ parameters, directly or transitively (the referenced
      # filters' own references, and theirs, and so on).
      #
      # Traversal is a breadth-first walk over the reference graph that issues only one query per level
      # (all referenced filters of the current frontier are loaded at once), and a visited set bounds it
      # so cycles cannot loop forever.
      #
      # @param types [Array<String>] the filter parameter types to follow
      # @param from [Array<Hash>] the filter parameters to start from
      # @return [Set<String>] the referenced collection ids
      def referenced_ids_nested(types:, from: parameters)
        visited = Set.new
        frontier = self.class.referenced_stored_filter_ids(from, types:)

        until frontier.empty?
          visited.merge(frontier)
          next_parameters = self.class.where(id: frontier).pluck(:parameters)
          frontier = next_parameters.flat_map { |params| self.class.referenced_stored_filter_ids(params, types:) }
            .uniq - visited.to_a
        end

        visited
      end

      private

      def must_not_reference_itself
        errors.add(:parameters, :self_referential) if self_referential?
      end
    end
  end
end
