# frozen_string_literal: true

module DataCycleCore
  module FilterConcern
    extend ActiveSupport::Concern
    include DataCycleCore::FilterTreeConcern

    DEFAULT_PAGE_SIZE = 25
    # Sentinel used in place of a concept scheme id (`ctl_id`) to render the
    # dashboard tree view grouped by external system instead of by concept.
    EXTERNAL_SYSTEM_TREE_ID = 'external_systems'
    PAGE_PARAMS_SCHEMA = DataCycleCore::BaseSchema.params do
      optional(:page).filled(:integer)
      optional(:tree_page).filled(:integer)
    end
    SORT_PARAMS_SCHEMA = DataCycleCore::BaseSchema.params do
      optional(:s).hash do
        optional(:v).hash do
          optional(:o).filled(:string, included_in?: ['DESC', 'ASC'])
          optional(:m).maybe(:string)
        end
      end
    end

    def get_filtered_results(query: nil, user_filter: { scope: 'backend' }, watch_list: nil)
      @stored_filter ||= DataCycleCore::StoredFilter.new
      @filters = pre_filters.reject { |f| DataCycleCore::DataHashService.blank?(f['v']) }
      @stored_filter.apply_sorting_from_parameters(sort_params: sort_params.dup, filters: @filters)
      @stored_filter.parameters ||= @filters || []
      @language ||= Array(params.fetch(:language) { @stored_filter.language || [current_user.default_locale] })
      @stored_filter.language = @language
      @sort_params = @stored_filter.sort_parameters
      @filter_reset = filter_reset?(@stored_filter)
      @stored_filter.apply_user_filter(current_user, user_filter, @filter_reset) if user_filter.present?
      query = @stored_filter.apply(query: query&.dup, skip_ordering: @count_only, watch_list:)

      # dashboard chips: user filters live outside `parameters`, so include them via
      # #parameters_with_user_filters to keep the user/forced filter chips visible.
      @filters = @stored_filter.parameters_with_user_filters.select { |f| f.key?('c') }.each { |f| f['identifier'] = SecureRandom.hex(10) }
      @selected_concepts = selected_concepts_by_id(@filters)

      query
    end

    def apply_filter(filter_id:, api_only: false)
      @stored_filter = DataCycleCore::StoredFilter.find(filter_id)
      raise ActiveRecord::RecordNotFound if api_only && !@stored_filter.api

      @stored_filter.update_column(:seen_at, Time.zone.now)
    end

    def save_filter(new_filter: nil)
      new_filter ||= @stored_filter
      new_filter.user_id ||= current_user.id
      new_filter.name = filter_params[:name] if params[:stored_filter].present? && filter_params[:name].present? && !new_filter.persisted?
      # persist only the form-derived parameters, never the user filters: those are resolved per viewer at
      # read time (see StoredFilter#user_filter_parameters), so a filter saved by a restricted user must not
      # carry that restriction for everyone who later opens it.
      new_filter.parameters = @stored_filter.parameters
      new_filter.language = Array(params.fetch(:language) { @stored_filter.language || [current_user.default_locale] })
      new_filter.sort_parameters = @stored_filter.sort_parameters
      new_filter.save
      new_filter
    end

    def pre_filters
      # @pre_filters is used to override pre_filters
      @pre_filters ||= params
        .to_unsafe_hash[:f]
        .presence
        &.values
        &.then { |filters| dashboard_request_filters(filters) } || []
    end

    def sort_params
      # @sort_params is used to override sort_params
      @sort_params ||= Array.wrap(params_for(SORT_PARAMS_SCHEMA).dig(:s, :v)&.compact_blank.presence)
    end

    def set_instance_variables_by_view_mode(query: nil, user_filter: { scope: 'backend' }, watch_list: nil)
      set_view_mode

      return @total_count = total_count(query:, user_filter:) if count_only_params[:count_only].present?

      case @mode
      when 'tree'
        set_tree_variables(query:, user_filter:, watch_list:)
      when 'map'
        page_size = DataCycleCore.main_config.dig(:ui, :dashboard, :page, :size)&.to_i || DEFAULT_PAGE_SIZE
        @contents = get_filtered_results(query:, user_filter:, watch_list:)
          .page(page_params[:page])
          .per(page_size)
          .without_count
      else
        set_grid_variables(query:, user_filter:, watch_list:)
      end
    end

    private

    # The submitted filters as the dashboard takes them, without those it drops. The similar_to
    # filters of the imageFinderPixie (#47880) - "Ähnlich zu" an image, "Bilder zu" a search term,
    # also in a union's branch - are taken only for a source the viewer may see, and with one term
    # per request, so they are read together: see StoredFilterExtensions::SimilaritySources.
    #
    # @param filters [Array<Hash>] the request's filters
    # @return [Array<Hash>]
    def dashboard_request_filters(filters)
      DataCycleCore::StoredFilter.similarity_request_filters(filters, current_user).select do |filter|
        filter['t'].to_s == DataCycleCore::StoredFilterExtensions::SimilaritySources::FILTER_TYPE ||
          (DataCycleCore::StoredFilter.request_filter?(filter) && !DataCycleCore::StoredFilter.narrows_nothing?(filter))
      end
    end

    # The concepts a filter chip has to name, indexed by id: the chip prints a concept, while the
    # filter holds ids in its `v`. PublicationsController renders the same chips and had grown its own
    # copy of this, which then drifted - it asked for `t == 'geo_within_classification'`, a `t` no
    # filter carries (the `t` is `geo_filter`, and only its advanced type in `q` says which geo filter
    # it is), so a radius-filtered publications dashboard printed bare ids.
    #
    # @param filters [Array<Hash>] stored filter parameters, each with the `t`/`q`/`v` keys
    # @return [Hash{String => DataCycleCore::Concept}]
    def selected_concepts_by_id(filters)
      DataCycleCore::Concept
        .where(id: filters.select { |f| concept_ids_in_filter_value?(f) }.pluck('v').flatten.compact.uniq)
        .includes(:concept_path)
        .index_by(&:id)
    end

    def concept_ids_in_filter_value?(filter)
      filter['t'] == 'concept_ids' ||
        (filter['t'] == 'geo_filter' && filter['q'] == 'geo_within_classification') ||
        (filter['t'] == 'advanced_attributes' && filter['q'] == 'concept_ids')
    end

    def set_grid_variables(query:, user_filter:, watch_list: nil)
      filtered_results = get_filtered_results(query:, user_filter:, watch_list:)
      return defer_results if request.format.html?

      page_size = DataCycleCore.main_config.dig(:ui, :dashboard, :page, :size)&.to_i || DEFAULT_PAGE_SIZE
      @contents = filtered_results.content_includes.page(page_params[:page]).per(page_size).without_count
      preload_watch_list_memberships(@contents)
    end

    # An HTML page renders its filter at once and leaves the grid or list to a second request, so the
    # page is usable before the content query and its tiles are done: search_results_loader.js posts
    # the page's search back as JSON, which renders `_results_content` with the page given here.
    def defer_results
      @deferred_results_params = { page: page_params[:page] }.compact
    end

    # How each tile's watch-list icon marks its content (CollectionHelper#watch_list_link_icon), in one
    # query for every tile - rendered per tile, each would ask on its own. Each call merges into what
    # an earlier one preloaded, so the concept tree preloads both its contents and its related ones.
    #
    # @param contents [ActiveRecord::Relation, Array<DataCycleCore::Thing>] the contents of the tiles
    # @return [void]
    def preload_watch_list_memberships(contents)
      (@watch_list_memberships ||= {}).merge!(DataCycleCore::WatchList.memberships_for(contents.map(&:id), current_ability))
    end

    def linked_stored_filter(collection = nil)
      DataCycleCore::StoredFilter.linked_filter_for_api(user: current_user, collection:, content_id: @content&.id)
    end

    # used only in APIv4 and sync_api
    def build_search_query
      endpoint_id = permitted_params[:id]
      @linked_stored_filter = nil

      if endpoint_id.present?
        @collection = DataCycleCore::Collection.by_id_or_slug(endpoint_id).first!

        authorize! :api, @collection unless self.class.module_parents.include?(DataCycleCore::Mvt) && any_authenticity_token_valid?

        @stored_filter = @collection if @collection.is_a?(DataCycleCore::StoredFilter)
        @watch_list = @collection if @collection.is_a?(DataCycleCore::WatchList)
        @linked_stored_filter = linked_stored_filter(@collection)
        @classification_trees_parameters |= Array.wrap(@collection.concept_scheme_ids)
        @classification_trees_filter = @classification_trees_parameters.present?
      end

      filter = @stored_filter || DataCycleCore::StoredFilter.new
      filter.language = @language
      filter.apply_user_filter(current_user, { scope: 'api' })
      filter.apply_sorting_from_api_parameters(permitted_params.to_h)

      query = filter.cached.apply(watch_list: @watch_list) do |search|
        apply_filters(search.watch_list_id(@watch_list&.id), permitted_params&.dig(:filter))
      end

      append_filters(query, permitted_params)
    end

    def set_view_mode
      @mode = if mode_params[:mode].in?(['list', 'tree', 'map'])
                mode_params[:mode].to_s
              else
                'grid'
              end
    end

    def total_count(query: nil, user_filter: { scope: 'backend' })
      @count_only = true
      @target = count_only_params[:target]
      concept = DataCycleCore::Concept.find(mode_params[:ct_id]) if mode_params[:ct_id].present?
      total_count = get_filtered_results(query:, user_filter:)
      total_count = total_count.with_geometry if @mode == 'map'
      @count_mode = count_only_params[:count_mode]
      @content_class = count_only_params[:content_class]

      case @count_mode
      when 'container'
        total_count = total_count.part_of(mode_params[:con_id])
      when 'concept'
        total_count = total_count.concept_ids_without_subtree(concept.id)
      when 'concept_related'
        total_count = total_count.concept_ids_without_subtree_with_related(concept.id)
      when 'concept_recursive'
        total_count = total_count.concept_ids_with_subtree(concept.id)
      when 'concept_scheme'
        total_count = total_count.concept_scheme_ids(mode_params[:ctl_id])
      when 'external_system'
        total_count = total_count.external_source([mode_params[:es_id]])
      end

      total_count.count
    end

    def load_stored_filter
      apply_filter(filter_id: params[:stored_filter])
    end

    def load_last_filter
      last_id = current_user.stored_filters.recently_seen&.pick(:id)

      apply_filter(filter_id: last_id) if last_id.present?
    end

    def filter_params
      params.expect(stored_filter: [:id, :name])
    end

    def mode_params
      params.permit(:mode, :ct_id, :con_id, :ctl_id, :cpt_id, :es_id)
    end

    def count_only_params
      params.permit(:target, :count_only, :count_mode, :content_class)
    end

    def load_previous_page?
      request.format.html? &&
        params.slice(:stored_filter, :f, :reset).blank? &&
        session[:return_to].present? &&
        request.path == Addressable::URI.parse(session[:return_to].to_s).path
    end

    def load_previous_page
      redirect_to(session.delete(:return_to)) && return
    end

    def filter_reset?(stored_filter)
      params.permit(:reset)[:reset].present? || (!stored_filter.persisted? && params.slice(:stored_filter, :f).blank?)
    end

    def page_params
      params_for(PAGE_PARAMS_SCHEMA)
    end
  end
end
