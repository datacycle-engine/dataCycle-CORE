# frozen_string_literal: true

module DataCycleCore
  # The tree view (mode=tree) of the result pages FilterConcern fills: the nodes of a concept scheme or
  # of the external systems that contents are imported from, and the contents of the node a request opens.
  module FilterTreeConcern
    extend ActiveSupport::Concern

    private

    def set_tree_variables(query:, user_filter:, watch_list:)
      return set_external_system_tree_variables(query:, user_filter:) if mode_params[:ctl_id] == FilterConcern::EXTERNAL_SYSTEM_TREE_ID

      @concept_scheme = DataCycleCore::ConceptScheme.find_by(id: mode_params[:ctl_id])

      # unresolvable tree context (e.g. a stale/blank ctl_id): fall back to the grid view
      if @concept_scheme.nil?
        @mode = 'grid'
        return set_grid_variables(query:, user_filter:, watch_list:)
      end

      if mode_params[:con_id].present? && request.xhr?
        @parent_concept = DataCycleCore::Concept.find(mode_params[:cpt_id])
        @container = DataCycleCore::Thing.find(mode_params[:con_id])
        @contents = get_filtered_results(query:, user_filter:)
          .part_of(@container.id)
        tmp_count = @contents.count
        @contents = @contents.content_includes.page(page_params[:page])
        preload_watch_list_memberships(@contents)

        @page = @contents.current_page
        @total_count = @contents.instance_variable_set(:@total_count, tmp_count)
        @total_pages = @contents.total_pages
      elsif mode_params[:ct_id].present?
        @concept = DataCycleCore::Concept.find(mode_params[:ct_id])
        @concepts = tree_concepts(@concept.children)

        filtered_results = get_filtered_results(query:, user_filter:)

        @contents = filtered_results.concept_ids_without_subtree(@concept.id)
        @contents_related = filtered_results.concept_ids_related(@concept.id)

        total_count = @contents.count
        total_count_related = @contents_related.count

        @contents = @contents.content_includes.page(page_params[:page])
        @contents = @contents.tap { |rel| rel.send(:load_records, []) } if total_count.zero?
        preload_watch_list_memberships(@contents)

        @contents_related = @contents_related.content_includes.page(page_params[:page])
        @contents_related = @contents_related.tap { |rel| rel.send(:load_records, []) } if total_count_related.zero?
        preload_watch_list_memberships(@contents_related)

        @page_related = @contents_related.current_page
        @total_count_related = @contents_related.instance_variable_set(:@total_count, total_count_related)
        @total_pages_related = @contents_related.total_pages

        @page = @contents.current_page
        @total_count = @contents.instance_variable_set(:@total_count, total_count)
        @total_pages = @contents.total_pages
      else
        @concepts = tree_concepts(@concept_scheme.concepts.roots)
        get_filtered_results(query:, user_filter:) # set default parameters for filters
      end

      @tree_page = @concepts&.current_page
      @tree_total_pages = @concepts&.total_pages
    end

    # One page of dashboard tree nodes. `Inhaltstypen` hides the content types that are excluded
    # from filtering everywhere else (see DataCycleCore.excluded_filter_classifications).
    def tree_concepts(concepts)
      concepts = concepts.where.not(internal_name: DataCycleCore.excluded_filter_classifications) if @concept_scheme.name == 'Inhaltstypen'

      concepts
        .includes(:concept_path, :external_system, children: :concept_path)
        .page(page_params[:tree_page])
    end

    # Builds the dashboard tree view grouped by external system (the "imported from" breakdown):
    # lists the active import external systems as tree nodes. Each node's content count is loaded
    # lazily via the `external_system` count mode (see #total_count). Clicking a node expands the
    # contents imported from that system (loaded via xhr, see #set_external_system_contents).
    def set_external_system_tree_variables(query:, user_filter:)
      @external_system_tree = true
      @external_system = DataCycleCore::ExternalSystem.find_by(id: mode_params[:es_id]) if mode_params[:es_id].present?

      # an xhr request for a selected system is a drill-in (or load-more) that renders only the
      # contents fragment; the full html page always renders the external-system node list
      return set_external_system_contents(query:, user_filter:) if @external_system && request.xhr?

      @external_systems = DataCycleCore::ExternalSystem.with_import_config.where(deactivated: false).order(:name)
      get_filtered_results(query:, user_filter:) # set default parameters for filters
    end

    # Paged list of contents imported from a single external system (its primary source).
    def set_external_system_contents(query:, user_filter:)
      contents = get_filtered_results(query:, user_filter:).external_source([@external_system.id])
      total_count = contents.count

      @contents = contents.content_includes.page(page_params[:page])
      @contents = @contents.tap { |rel| rel.send(:load_records, []) } if total_count.zero?
      preload_watch_list_memberships(@contents)

      @page = @contents.current_page
      @total_count = @contents.instance_variable_set(:@total_count, total_count)
      @total_pages = @contents.total_pages
    end
  end
end
