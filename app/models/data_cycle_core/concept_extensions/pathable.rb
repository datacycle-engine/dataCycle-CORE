# frozen_string_literal: true

module DataCycleCore
  module ConceptExtensions
    # Where a concept sits in its scheme: the materialised path it is reachable through, and the
    # writes that move it somewhere else or take its subtree down with it.
    #
    # concept_paths and concept_paths_transitive are trigger-maintained projections of `concepts` and
    # the `broader` concept_links, so every method here either reads a path or writes a link and lets
    # the triggers catch up - except #delete_transitive_paths_through_subtree, which spares them work.
    module Pathable
      extend ActiveSupport::Concern

      # The advisory lock of .one_tree_change_at_a_time, as ApplicationRecord.one_at_a_time's namespace and key.
      TREE_CHANGE_LOCK = ['DataCycleCore::Concept', 'broader'].freeze

      included do
        belongs_to :concept_path, primary_key: :id, foreign_key: :id, inverse_of: false

        # all three are removed by the FK ON DELETE CASCADE on concept_id
        has_many :concept_paths_transitive

        has_many :descendant_paths, ->(c) { unscope(:where).where('ancestor_ids @> ARRAY[?]::uuid[]', c.id) }, class_name: 'DataCycleCore::ConceptPath', inverse_of: false
        has_many :descendants, through: :descendant_paths, source: :concept

        delegate :full_path_names, to: :concept_path

        scope :by_full_path_arrays, ->(full_paths) { full_paths.blank? ? none : includes(:concept_path).where('concept_paths.full_path_names IN (?)', Array.wrap(full_paths).map { |p| p.map { |v| v.to_s.strip }.reverse.to_pg_array }).references(:concept_path) } # rubocop:disable Rails/WhereEquals
        scope :by_full_paths, ->(full_paths) { full_paths.blank? ? none : includes(:concept_path).where('concept_paths.full_path_names IN (?)', Array.wrap(full_paths).map { |p| p.split('>').map(&:strip).reverse.to_pg_array }).references(:concept_path) } # rubocop:disable Rails/WhereEquals
        scope :search, ->(q) { includes(:concept_path).where("ARRAY_TO_STRING(ARRAY_REVERSE(full_path_names), ' > ') ILIKE :q OR (concepts.description_i18n ->> :locale) ILIKE :q OR (concepts.name_i18n ->> :locale) ILIKE :q", { locale: I18n.locale, q: "%#{q.squish.gsub(/\s/, '%')}%" }).references(:concept_path) }
        scope :order_by_similarity, lambda { |term|
          max_cardinality = DataCycleCore::ConceptPath.pluck(Arel.sql('MAX(CARDINALITY(full_path_names))')).max
          order_string = (1..max_cardinality).map { |c| "COALESCE(10 ^ #{max_cardinality - c} * (1 - (full_path_names[#{c}] <-> :term)), 0)" }.join(' + ')
          order_string += ' DESC'

          joins(:concept_path).reorder(nil).order(
            Arel.sql(ActiveRecord::Base.send(:sanitize_sql_array, [order_string, { term: }]))
          )
        }
      end

      class_methods do
        # Runs the block under the lock every write that can re-parent a concept takes, held until the
        # outermost transaction ends. Two such writes that each pass #ensure_outside_subtree! on their
        # own - one moving A below B, the other B below A - would close a cycle together; the second
        # one now waits for the first and then checks against its result (Redmine #52535).
        #
        # The wait and the block run without a statement_timeout: a bulk import holds the lock for its
        # whole statement, and dc-sync, geoshape and the other importers call move_to_scheme with
        # database.yml's minute still in effect, so every caller waits for as long as the holder runs.
        # Only the classification administration caps its wait, with a lock_timeout
        # (ConceptTreeChangeActions).
        #
        # @return [Object] what the block returns
        def one_tree_change_at_a_time(&)
          transaction do
            connection.exec_query('SET LOCAL statement_timeout = 0;')
            one_at_a_time(*TREE_CHANGE_LOCK, &)
          end
        end

        # The cycle check of the set-based writes (ConceptSchemeExtensions::BulkImport), which re-parent
        # without #ensure_outside_subtree!. Walks the `broader` links rather than concept_paths: a cycle
        # has no root to derive paths from, and upsert_concept_paths leaves a concept's last path row
        # in place.
        #
        # @param concept_ids [Array<String>] the concepts whose `broader` link was just written
        # @raise [DataCycleCore::Error::ConceptCycleError] for the first of them whose links lead back to it
        def ensure_acyclic!(concept_ids)
          return if concept_ids.blank?

          cycle_start_id = connection.select_value(sanitize_sql_array([<<~SQL.squish, { concept_ids:, broader: DataCycleCore::ConceptLink::LINK_TYPE_BROADER }]))
            WITH RECURSIVE ancestors(start_id, parent_id) AS (
              SELECT concept_links.child_id, concept_links.parent_id
              FROM concept_links
              WHERE concept_links.link_type = :broader
                AND concept_links.child_id = ANY(ARRAY[:concept_ids]::uuid[])
                AND concept_links.parent_id IS NOT NULL
              UNION
              SELECT ancestors.start_id, concept_links.parent_id
              FROM ancestors
                JOIN concept_links ON concept_links.child_id = ancestors.parent_id AND concept_links.link_type = :broader
              WHERE concept_links.parent_id IS NOT NULL AND ancestors.parent_id <> ancestors.start_id
            )
            SELECT ancestors.start_id FROM ancestors WHERE ancestors.parent_id = ancestors.start_id LIMIT 1
          SQL
          return if cycle_start_id.nil?

          concept = find(cycle_start_id)
          raise DataCycleCore::Error::ConceptCycleError.new(concept, concept.parent_id)
        end

        def with_descendants
          query = is_a?(ActiveRecord::Relation) ? self : all

          query.unscoped
            .joins(:concept_path)
            .where('full_path_ids && ARRAY[?]::uuid[]', query.pluck(:id))
        end

        def custom_find_by_full_path(full_path)
          includes(:concept_path)
            .where("ARRAY_TO_STRING(ARRAY_REVERSE(full_path_names), ' > ') ILIKE ?", full_path)
            .references(:concept_paths)
            .first
        end

        def custom_find_by_full_path!(full_path)
          custom_find_by_full_path(full_path) || raise(ActiveRecord::RecordNotFound)
        end
      end

      def full_path
        concept_path&.full_path_names&.reverse&.join(' > ')
      end

      # The concepts above this one, nearest first. concept_paths.ancestor_ids holds exactly them -
      # neither this concept nor its scheme, which is why the scheme is asked for separately wherever
      # a display needs it (see ConceptScheme#ancestors, which is empty by the same token).
      def ancestors
        return [] unless concept_path

        concept_path.ancestor_concepts
      end

      def find_content_template(templates)
        template = templates.find { |t| t.schema&.dig('properties', 'data_type', 'default_value') == name }

        return template if template.present?

        parent&.find_content_template(templates)
      end

      # Moves this concept under +new_path+, creating the missing intermediate concepts. When the path
      # already resolves to a concept, this one is folded into it instead.
      #
      # @param new_path [Array<String>, String] scheme name or concept id, then the names below it
      # @param destroy_children [Boolean] fold this concept's descendants into it before moving
      # @return [DataCycleCore::Concept, nil] the concept the caller ends up at
      # @raise [DataCycleCore::Error::ConceptCycleError] when the path leads through this concept -
      #   checked before the descendants are folded in, which would take the new parent's path along
      def move_to_path(new_path, destroy_children: false)
        return if new_path.blank?

        new_path = Array.wrap(new_path)

        if new_path.first.uuid?
          new_concept = DataCycleCore::Concept.find_by(id: new_path.first)
          target_scheme = new_concept&.concept_scheme
        else
          target_scheme = DataCycleCore::ConceptScheme.find_by(name: new_path.first)
          new_concept = DataCycleCore::Concept.includes(:concept_path).find_by(concept_paths: { full_path_names: new_path.reverse })
        end

        return if target_scheme.nil?

        self.class.one_tree_change_at_a_time do
          if new_concept.nil?
            new_parent = target_scheme.create_concept(*new_path[1...-1].map { |c| { name: c } })
            ensure_outside_subtree!(new_parent&.id)

            merge_children_into_self if destroy_children
            move_to_scheme(new_parent&.id, target_scheme.id)
            new_concept = self
          else
            merge_with_children(new_concept, destroy_children:)
          end
        end

        new_concept
      end

      # This concept and every concept below it along the `broader` links: the concepts
      # #destroy_subtree takes along. #descendants reads concept_paths instead, which are derived
      # from a root - they miss a concept created below an orphan, and keep the last row of one that
      # a cycle has taken out of the subtree.
      #
      # @return [ActiveRecord::Relation<DataCycleCore::Concept>]
      def linked_subtree
        self.class.where(<<~SQL.squish, id:, broader: DataCycleCore::ConceptLink::LINK_TYPE_BROADER)
          concepts.id IN (
            WITH RECURSIVE subtree(id) AS (
              SELECT :id::uuid
              UNION
              SELECT concept_links.child_id
              FROM concept_links
                JOIN subtree ON subtree.id = concept_links.parent_id
              WHERE concept_links.link_type = :broader
            )
            SELECT subtree.id FROM subtree
          )
        SQL
      end

      # The ids of #linked_subtree, read without loading a concept.
      #
      # @return [Array<String>]
      def linked_subtree_ids
        linked_subtree.unscope(:order).ids
      end

      # Moves this concept behind +previous_sibling+, or first below +parent_concept+.
      def move_after(target_scheme, previous_sibling, parent_concept = nil)
        parent_concept = previous_sibling&.parent if parent_concept.nil?

        transaction do
          ActiveRecord::Base.connection.exec_query('SET LOCAL statement_timeout = 0;')
          move_to_scheme(parent_concept&.id, target_scheme.id)
          update_columns(updated_at: Time.zone.now, order_a: previous_sibling&.reload&.order_a || parent_concept&.reload&.order_a || 0)
        end
      end

      # Re-parents this concept. The subtree follows on its own: concept_scheme_id is a column per
      # concept, and concepts_propagate_scheme_trigger rewrites the descendants' copy.
      #
      # The scheme is written before the link, so the collected_concept_contents the link's triggers
      # regenerate already carry it (Redmine #52535); a scheme change without a new parent - a root
      # moving into another scheme - is regenerated by the scheme-change triggers of 20261102115305.
      #
      # A call that changes neither returns before .one_tree_change_at_a_time: ImportClassifications
      # passes every node it re-imports through here.
      #
      # @param parent_concept_id [String, nil] nil makes this concept a root of +concept_scheme_id+
      # @raise [DataCycleCore::Error::ConceptCycleError] when +parent_concept_id+ is this concept or
      #   one of its descendants
      def move_to_scheme(parent_concept_id, concept_scheme_id)
        return if concept_scheme_id.nil?
        return if parent_concept_id == parent_concept_link.parent_id && concept_scheme_id == self.concept_scheme_id

        self.class.one_tree_change_at_a_time do
          ensure_outside_subtree!(parent_concept_id)

          update_columns(concept_scheme_id:, updated_at: Time.zone.now) if self.concept_scheme_id != concept_scheme_id
          # A nil +parent_concept_id+ makes this concept a root of its scheme, which is the NULL parent
          # its `broader` link then carries - the link itself stays, see DataCycleCore::ConceptLink.
          parent_concept_link.update(parent_id: parent_concept_id)
        end

        add_things_cache_invalidation_job
        add_things_search_update_job
        add_things_webhooks_job_update
        # no callback covers a move: the writes land on concept_links and on the descendants,
        # and move_after bypasses the concept's own with update_columns. Reloaded because the
        # lines above can memoize the scheme from before the move.
        add_linked_things_computed_properties_job(reload_concept_scheme&.name)
      end

      private

      # Redmine #52535: a concept below itself or one of its descendants closes a `broader` cycle that
      # never reaches a root, and paths are walked from a root - the whole cycle would lose its
      # concept_paths_transitive and collected_concept_contents. One primary-key lookup on
      # concept_paths, whose ancestor_ids hold every concept above the target; callers run it under
      # .one_tree_change_at_a_time, so it sees every move that committed before.
      #
      # @param target_id [String, nil] the concept to move below or merge into
      # @raise [DataCycleCore::Error::ConceptCycleError]
      def ensure_outside_subtree!(target_id)
        return if target_id.nil?
        return unless target_id == id || descendant_paths.exists?(id: target_id)

        raise DataCycleCore::Error::ConceptCycleError.new(self, target_id)
      end

      # Redmine #52535: the subtree goes with its root, as the delete dialog announces ("Diese werden
      # mitgelöscht!") - a has_many :through's dependent: :destroy removed only the children's link
      # rows. One destroy! per child runs the callbacks each concept owes its contents, all the way
      # down. Reloaded, since a merge hands the children over before it destroys the source; a child
      # among the ids above it closes a `broader` cycle and is being destroyed already.
      def destroy_subtree
        ancestor_ids = [*destroying_ancestor_ids, id]
        subtree_children = children.reload.reject { |child| ancestor_ids.include?(child.id) }
        return if subtree_children.empty?

        delete_transitive_paths_through_subtree if destroying_ancestor_ids.nil?

        subtree_children.each do |child|
          child.destroying_ancestor_ids = ancestor_ids
          child.destroy!
        end
      end

      # A destroy cascades the concept's concept_paths_transitive rows, and their trigger regenerates
      # collected_concept_contents of every concept on them - the tree's root included, so every
      # content of the tree, once per descendant. Deleted up front, every path is regenerated once and
      # the cascades below find nothing left: Tirol's 154 concepts in Zillertal took 12.6 s instead
      # of 90 s. The paths go by every concept #destroy_subtree takes along (#linked_subtree_ids), not
      # this one alone: a mapping from another scheme leads a path into the subtree past it, as 304 of
      # the 458 below Tirol. Without the feature nothing maintains or reads them.
      def delete_transitive_paths_through_subtree
        return unless DataCycleCore::Feature::TransitiveClassificationPath.enabled?

        DataCycleCore::ConceptPathsTransitive.where('full_path_ids && ARRAY[?]::uuid[]', linked_subtree_ids).delete_all
      end
    end
  end
end
