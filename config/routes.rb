# frozen_string_literal: true

DataCycleCore::Engine.routes.draw do
  uuid_regexp = /[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/

  devise_for :users, class_name: 'DataCycleCore::User', module: :devise,
                     skip: [:registrations],
                     controllers: {
                       passwords: 'data_cycle_core/passwords',
                       sessions: 'data_cycle_core/sessions',
                       registrations: 'data_cycle_core/registrations',
                       confirmations: 'data_cycle_core/confirmations',
                       omniauth_callbacks: 'data_cycle_core/omniauth'
                     }

  # only sign up is exposed via devise, editing/deleting the own account goes through
  # DataCycleCore::UsersController (/users/:id/edit) so the ability checks are applied.
  # mirrors DataCycleCore::User, which only includes :registerable for an enabled feature
  # -- without it devise would not have generated any registration route either
  if DataCycleCore::Feature::UserRegistration.enabled?
    devise_scope :user do
      get 'users/sign_up', to: 'registrations#new', as: :new_user_registration
      post 'users', to: 'registrations#create', as: :user_registration
    end
  end

  use_doorkeeper do
    controllers authorizations: 'oauth/authorizations',
                tokens: 'oauth/tokens',
                applications: 'oauth/applications',
                authorized_applications: 'oauth/authorized_applications',
                token_info: 'oauth/token_info'
  end
  # doorkeeper-openid_connect handles prompt and max_age only where controller_path equals this mapping, so it
  # has to name data_cycle_core/oauth/authorizations, the controller the engine's namespace routes to
  Doorkeeper::Rails::Routes.mapping[:authorizations][:controllers] = 'data_cycle_core/oauth/authorizations'
  use_doorkeeper_openid_connect do
    controllers userinfo: 'oauth/userinfo',
                discovery: 'oauth/discovery'
  end

  authenticated :user do
    root 'backend#index', as: :authenticated_root
  end

  # Feature routes serve the backend, so they need its login (#52503) - the feature gems' routes
  # included. A route that authenticates otherwise, like /n8n_mcp, is drawn outside this block.
  authenticate do
    DataCycleCore.features.each_key do |key|
      feature = DataCycleCore::Feature[key]
      feature.routes_module.extend(self) if feature&.enabled? && feature.routes_module
    end
  end

  authenticate do
    post '/', to: 'backend#index'
  end

  match '/401', to: 'exceptions#unauthorized_exception', via: :all, as: :unauthorized_exception
  match '/404', to: 'exceptions#not_found_exception', via: :all, as: :not_found_exception
  match '/409', to: 'exceptions#conflict_exception', via: :all, as: :conflict_exception
  match '/422', to: 'exceptions#unprocessable_entity_exception', via: :all, as: :unprocessable_entity_exception
  match '/500', to: 'exceptions#internal_server_error_exception', via: :all, as: :internal_server_error_exception
  match '/503', to: 'exceptions#service_unavailable_exception', via: :all, as: :service_unavailable_exception

  root to: redirect('users/sign_in')

  scope module: 'static', path: 'docs', as: :docs, defaults: { root_path: 'docs' } do
    get '/', action: :show
    get '/*path', action: :show, as: :with
  end

  # Unlike the customer-facing /docs, /guides documents dataCycle internals (#51344), so it is
  # gated here — `can?(:show, :guides)` only hides the sidebar entry, not the route.
  authenticate do
    scope module: 'static', path: 'guides', as: :guides, defaults: { root_path: 'guides' } do
      get '/', action: :show
      get '/*path', action: :show, as: :with
    end
  end

  scope module: 'static', path: 'static', as: :static, defaults: { root_path: 'static' } do
    get '/*path', action: :show, as: :with
  end

  # Behind a login, unlike /docs: the notes name the exact versions an installation runs and what
  # each release fixed, its security fixes included.
  authenticate do
    scope path: 'release_notes', as: :release_notes do
      get '/', to: 'release_notes#index'
      get '/:slug', to: 'release_notes#show', as: :module, constraints: { slug: /[a-zA-Z0-9_-]+/ }
    end
  end

  authenticate do
    post '/assets/imgproxy_url/:id', to: 'missing_asset#imgproxy_url', as: :imgproxy_url, defaults: { format: :json }, constraints: {
      id: uuid_regexp
    }
  end

  get '/assets/:klass/:id/:version(/:file)', to: 'missing_asset#show', as: 'local_asset', constraints: {
    klass: /(image|audio|video|pdf|text_file|data_cycle_file|srt_file)/,
    id: uuid_regexp,
    file: /.*/
  }

  get '/assets/:id(/:file)', to: 'missing_asset#show', as: 'local_blob', constraints: {
    file: /.*/
  }

  get '/processed/:klass/:id(/:file)', to: 'missing_asset#processed', constraints: {
    klass: /(image|audio|video|pdf|text_file|data_cycle_file|srt_file)/,
    id: uuid_regexp
  }

  authenticate do
    get '/schema', to: 'schema#index'
    get '/schema/:id', to: 'schema#show', as: :schema_details
  end
  # Browsers (Accept: text/html) get the interactive viewer directly at the
  # endpoint; API clients and the viewer's own spec fetch (application/json,
  # */*, or no Accept header) fall through to the JSON document in the api/config
  # namespace below. We match on the literal presence of "text/html" in the Accept
  # header rather than req.format.html? on purpose: Rails resolves */* and a
  # missing Accept header to the :html format, which would route curl/API clients
  # (and the AuthenticationTest that expects a 401) to the viewer instead of the
  # JSON endpoint. Only real browsers advertise text/html, so this keeps the
  # public JSON API unchanged.
  # `format: false` keeps the viewer on the extension-less path only, so
  # /api/config/openapi.json always falls through to the JSON document even when a
  # browser (Accept: text/html) opens it directly.
  # The Accept check has to be a constraints BLOCK, not the `constraints:` option: the
  # option replaces the scope's constraint instead of adding to it, so `authenticate`
  # would silently stop gating the route and only CanCan would be left guarding it.
  authenticate do
    constraints(->(req) { req.headers['Accept'].to_s.include?('text/html') }) do
      get '/api/config/openapi', to: 'open_api_viewer#show', as: :openapi_viewer, format: false
    end
  end
  get '/info', to: 'frontend#info', as: :info
  get '/i18n/translate', to: 'application#translate'
  # get '/export', to: 'nothing' # this route is reserved for jsonld file exports via rake task

  authenticate do
    delete :clear_all_caches, controller: :application

    # user_id: nested member routes (become) look the id up themselves
    resources :users, only: [:index, :show, :edit, :update, :destroy], constraints: { id: uuid_regexp, user_id: uuid_regexp } do
      delete :lock, on: :member
      post :unlock, on: :member
      post :confirm, on: :member
      post :create_user, on: :collection
      get :search, on: :collection
      post :validate, on: :member
      post :validate, on: :collection
      get :consent, on: :collection
      post :update_consent, on: :collection
      post :become
      match '/index', via: [:get, :post], on: :collection, action: :index
      post :download_user_info_activity, on: :collection
    end

    resources :permissions, only: [:index]

    resources :user_groups, only: [:index, :edit, :update, :destroy] do
      post '/create', on: :collection, action: :create
      post '/', on: :collection, action: :index
    end

    scope '(/watch_lists/:watch_list_id)', defaults: { watch_list_id: nil } do
      resources(:things, controller: :things, except: :show) do
        get 'history/:history_id', action: :history, on: :member, as: :history
        post 'history/:history_id/restore_version', action: :restore_history_version, on: :member, as: :restore_history_version
        get 'external/:external_system_id/:external_key/edit', action: 'edit_by_external_key', on: :collection
        post :load_more_linked_objects, on: :member
        get :load_more_related, on: :member
        get :load_more_duplicates, on: :member
        get 'download/(:serialize_format)', on: :member, as: 'download', to: '/data_cycle_core/downloads#download_thing'
        get :download_zip, on: :member, to: '/data_cycle_core/downloads#download_thing_zip'
        get :download_indesign, on: :member, to: '/data_cycle_core/downloads#download_thing_indesign'
        post :create_duplication, on: :member
        delete :clear_cache, on: :member
        delete :destroy_auto_translate, on: :member
        post :validate, on: :member
        match :geojson_for_map_editor, on: :collection, via: [:get, :post], defaults: { format: 'application/vnd.geo+json' }
        post :validate, on: :collection
        get :compare, on: :collection
        get :select_search, on: :collection
        post :render_embedded_object, on: :member
        post :bulk_create, on: :collection
        delete :remove_locks, on: :member
        get 'split_view/:source_id', on: :member, action: :split_view, as: 'split_view'
        post :attribute_value, on: :member
        post :attribute_default_value, on: :collection, defaults: { format: 'application/json' }
        post :switch_primary_external_system, on: :member
        post :demote_primary_external_system, on: :member
        post :content_score, on: :collection
        post :create_external_connection, on: :member
        post :elevation_profile, on: :member
        delete :remove_external_connection, on: :member
        post 'trigger_webhooks/:webhook_action', on: :member, action: :trigger_webhooks, as: 'trigger_webhooks'
        get :content_classifier_form_body, on: :member
        # SECURITY (DC-01): one authorized Turbo-frame action per admin-panel tab (DataCycleCore::AdminPanelActions)
        DataCycleCore::AdminPanelActions::PANELS.each do |panel|
          get "admin_panel/#{panel}", on: :member, action: :"admin_panel_#{panel}", as: :"admin_panel_#{panel}"
        end
        match '/', on: :member, action: :show, via: [:get, :post], constraints: { id: uuid_regexp }
      end
    end
  end

  scope '(/watch_lists/:watch_list_id)', defaults: { watch_list_id: nil } do
    resources :things, controller: :things, only: [] do
      get 'asset/:type', on: :member, action: :asset, constraints: { type: /(content|thumb|original)/ }
    end
  end

  authenticate do
    resources :subscriptions, only: [:index, :destroy] do
      post '/create', on: :collection, action: :create
      post '/', on: :collection, action: :index
    end

    resources :stored_filters, only: [:index, :show, :create, :destroy], path: :search_history do
      get :search, on: :collection
      get :select_search_or_collection, on: :collection
      get :download_zip, on: :member, to: '/data_cycle_core/downloads#download_stored_filter_zip'
      get 'download/(:serialize_format)', on: :member, to: '/data_cycle_core/downloads#download_stored_filter', as: 'download'
      post :add_to_watchlist, on: :collection
      get :saved_searches, on: :collection
      # POST variant for the stored-filter-usage panel's links: with hundreds of ids, a GET query
      # string (ids[]=...) can exceed the URI length limit; POST sends them in the body instead.
      post :saved_searches, on: :collection
      get :render_update_form, on: :collection
      post :rebuild_cache, on: :member
    end

    defaults format: :json do
      resource :content_locks, only: :update do
        post :destroy, on: :collection
      end
    end

    scope('files') do
      resources :assets, only: [:index, :create, :update, :destroy] do
        get :find, on: :collection
        delete :delete, action: 'destroy_multiple', on: :collection
        delete :delete_all, action: 'destroy_all', on: :collection
      end
    end

    resource :downloads, only: [] do
      get '/things(/:id)(/:serialize_format)(/:version)', on: :member, action: 'things', as: 'things'
      get '/thing_collections(/:id)', on: :member, action: 'thing_collections', as: 'thing_collections'
      get '/watch_lists(/:id)(/:serialize_format)', on: :member, action: 'watch_lists', as: 'watch_lists'
      get '/watch_list_collections(/:id)', on: :member, action: 'watch_list_collections', as: 'watch_list_collections'
      get '/stored_filters(/:id)(/:serialize_format)', on: :member, action: 'stored_filters', as: 'stored_filters'
      get '/stored_filter_collections(/:id)', on: :member, action: 'stored_filter_collections', as: 'stored_filter_collections'
    end

    resources :data_links, except: [:show] do
      post :send_mail, on: :member
      patch :unlock, on: :member
      get :render_update_form, on: :collection
      get :get_text_file, on: :member
      match :download, on: :member, to: '/data_cycle_core/downloads#download_data_link', via: [:get, :post]
    end
  end

  resources :data_links, only: [:show]

  authenticate do
    resources :watch_lists do
      delete :remove_item, on: :member
      post :add_item, on: :member
      post :add_related_items, on: :collection
      get :bulk_edit, on: :member
      patch :bulk_update, on: :member
      post :validate, on: :member
      get :download_zip, on: :member, to: '/data_cycle_core/downloads#download_watch_list_zip'
      get :download_indesign, on: :member, to: '/data_cycle_core/downloads#download_watch_list_indesign'
      get 'download/(:serialize_format)', on: :member, to: '/data_cycle_core/downloads#download_watch_list', as: 'download'
      delete :bulk_delete, on: :member
      delete :clear, on: :member
      get :search, on: :collection
      patch :update_order, on: :member
      post '/', on: :member, action: :show
    end

    resources :classifications, only: [:index, :create] do
      put :update, on: :collection
      patch :update, on: :collection
      delete :destroy, on: :collection
      get :search, on: :collection
      get :find, on: :collection
      get :download, on: :collection
      patch :move, on: :collection
      patch :merge, on: :collection
      get :stored_filter_usage, on: :collection
      post :unlink_contents, on: :collection
      post :link_contents, on: :collection
      post :geometry, on: :collection
    end
  end

  resources :external_systems, only: [:index]

  # The MCP mounts also take the OAuth access token of a dataCycle login while Feature::AiCockpit is
  # enabled (OauthAccessTokenStrategy).
  # They come before the API's `authenticate` below, whose `endpoints/:id(/:content_id)` would
  # otherwise claim the endpoint mount's path and authenticate it with the default strategies alone.
  if DataCycleCore.main_config.dig(:api, :enabled)
    constraints(->(request) { DataCycleCore::OauthAccessTokenStrategy.authenticate_route!(request) }) do
      defaults format: :json do
        match '/api/mcp', to: 'api/mcp/mcp#create', as: :api_mcp, via: [:get, :post, :delete] if DataCycleCore::Feature::Mcp.mount_enabled?(:global)
        match '/api/v4(/:api_subversion)/endpoints/:id/mcp', to: 'api/v4/mcp#create', as: :api_v4_mcp, via: [:get, :post, :delete] if DataCycleCore.main_config.dig(:api, :v4, :enabled) && DataCycleCore::Feature::Mcp.mount_enabled?(:endpoint)
      end
    end
  end

  # Open WebUI's tool server for the user's n8n workflows takes its OAuth token alone. Inside
  # `authenticate`, whose default strategies refuse that token, it would answer Open WebUI with 401.
  # The tiles of the AI cockpit's start page and the user API's user creation take the KI-Plattform
  # portal's OAuth token (AiCockpitAccessTokenStrategy) as well as what they took before, so they
  # cannot go inside `authenticate` either. The user creation's route matches before the API's own,
  # which keeps the name api_v4_users_create.
  if DataCycleCore::Feature::AiCockpit.enabled?
    constraints(->(request) { DataCycleCore::OauthAccessTokenStrategy.authenticate_token_alone!(request) }) do
      match '/n8n_mcp', to: 'n8n_mcp#create', as: :n8n_mcp, via: [:get, :post, :delete], defaults: { format: :json }
    end

    constraints(->(request) { DataCycleCore::AiCockpitAccessTokenStrategy.authenticate_route!(request) }) do
      get '/ai_cockpit/chats', to: 'ai_cockpit#chats', as: :ai_cockpit_chats
      get '/ai_cockpit/workflows', to: 'ai_cockpit#workflows', as: :ai_cockpit_workflows
      patch '/ai_cockpit/workflows/:id/active', to: 'ai_cockpit#switch_workflow', as: :ai_cockpit_workflow_active
      post '/ai_cockpit/workflows/:id/run', to: 'ai_cockpit#run_workflow', as: :ai_cockpit_workflow_run
      get '/ai_cockpit/workflows/:id/executions/:execution_id', to: 'ai_cockpit#workflow_execution', as: :ai_cockpit_workflow_execution
      post '/api/v4(/:api_subversion)/users/create', to: 'api/v4/users#create', defaults: { format: :json } if DataCycleCore.main_config.dig(:api, :enabled) && DataCycleCore.main_config.dig(:api, :v4, :enabled)
    end
  end

  authenticate do
    resources :external_systems, only: [:create] do
      get :render_new_form, on: :collection
    end

    resources :schedules, only: [] do
      get :load_more, on: :member
    end

    namespace :dash_board, path: '/admin', as: :admin do
      get '/', action: :home, as: ''
      get :pg_stats
      post '/download/:id', action: :download, as: :download
      post '/download_full/:id', action: :download_full, as: :download_full
      post '/download_import/:id', action: :download_import, as: :download_import
      post '/import/:id', action: :import, as: :import
      post '/import_full/:id', action: :import_full, as: :import_full
      delete '/delete_queue/:id', action: :delete_queue, as: :delete_queue
      get :activities
      get '/activity_details/:type', action: :activity_details, as: :activity_details, defaults: { format: :json }

      get :import_module

      scope :maintenance do
        post :rebuild_classification_mappings
        get :computed_attributes_form
        post :update_computed_attributes
        get :flatten_grafana_dashboard_form
        post :flatten_grafana_dashboard
      end
    end

    get '/oembed', action: :fetch, controller: :oembed, defaults: { format: :json }

    get '/reports', to: 'reports#index'
    match '/download_reports', to: 'reports#download_report', via: [:get, :post]

    if DataCycleCore.main_config.dig(:api, :enabled)
      defaults format: :json do
        namespace :api do
          if DataCycleCore.main_config.dig(:api, :v1, :enabled)
            namespace :v1 do
              resources :stored_filters, only: [:show], path: :endpoints

              resources :classification_trees, only: [:index, :show] do
                get :classifications, on: :member
              end

              resources :collections, only: [:index, :show], controller: :watch_lists

              # TODO: refactor with new API implementation
              resources :events, only: [:index, :show]

              # type_regexp = Regexp.new(*DataCycleCore.content_tables.map(&:to_sym).join('|'))
              resources :contents, path: ':type', constraints: { type: /things/ }, only: [:show] do
                get :search, on: :collection
                patch :update, on: :member
              end

              get 'contents/search', to: 'contents#search'
              get 'contents/deleted', to: 'contents#deleted'

              scope 'external_sources/:external_source_id' do
                resource :things, only: [:show, :create, :update, :destroy], controller: :external_systems, path: ':type/:external_key', constraints: { type: /creative_work/ }
              end
            end
          end
          if DataCycleCore.main_config.dig(:api, :v2, :enabled)
            namespace :v2 do
              scope path: '(/:api_subversion)' do
                type_regexp = Regexp.new('organizations|persons|events|places|products|media_objects|creative_works')
                get 'endpoints/:id(/:type)', to: 'contents#index', constraints: { type: type_regexp }, as: 'stored_filter'

                resources(:organizations, :persons, :events, :places, :products, :media_objects, :creative_works, only: [:index, :show]) do
                  get :gpx, on: :member, to: '/data_cycle_core/downloads#download_gpx'
                end

                resources :things, only: [:index, :show] do
                  get :gpx, on: :member, to: '/data_cycle_core/downloads#download_gpx'
                end

                get 'contents/search(/:type)', to: 'contents#index', constraints: { type: type_regexp }, as: 'contents_search'
                get 'contents/deleted(/:type)', to: 'contents#deleted', constraints: { type: type_regexp }, as: 'contents_deleted'

                resources :classification_trees, only: [:index, :show] do
                  get :classifications, on: :member
                end

                resources :collections, only: [:index, :show], controller: :watch_lists

                scope 'external_sources/:external_source_id' do
                  resource :things, only: [:create, :update, :destroy], controller: :external_systems, path: ':type/:external_key', constraints: { type: /creative_work/ }
                end

                resources :external_systems, only: [:show], controller: :external_systems
              end
            end
          end
          if DataCycleCore.main_config.dig(:api, :v3, :enabled)
            namespace :v3 do
              scope path: '(/:api_subversion)' do
                type_regexp = Regexp.new('organizations|persons|events|places|products|media_objects|creative_works')
                match 'endpoints/:id(/:type)(/:content_id)', to: 'contents#index', constraints: { type: type_regexp }, as: 'stored_filter', via: [:get, :post]

                resources(:organizations, :persons, :events, :places, :products, :media_objects, :creative_works, only: []) do
                  get :gpx, on: :member, to: '/data_cycle_core/downloads#download_gpx'
                end

                resources :things, only: [] do
                  get :gpx, on: :member, to: '/data_cycle_core/downloads#download_gpx'
                end

                ['organizations', 'persons', 'events', 'places', 'products', 'media_objects', 'creative_works'].each do |content_type|
                  match content_type, to: "#{content_type}#index", as: content_type, via: [:get, :post]
                  match "#{content_type}/:id", to: "#{content_type}#show", as: content_type.singularize, via: [:get, :post]
                end

                match :things, to: 'things#index', via: [:get, :post]
                match 'things/:id', to: 'things#show', as: 'thing', via: [:get, :post]

                match 'contents/search(/:type)', to: 'contents#index', constraints: { type: type_regexp }, as: 'contents_search', via: [:get, :post]
                match 'contents/deleted(/:type)', to: 'contents#deleted', constraints: { type: type_regexp }, as: 'contents_deleted', via: [:get, :post]

                get 'authorize/download_token', to: 'contents#download_token'

                resources :classification_trees, only: [] do
                  match 'classifications(/:classification_id)', on: :member, action: 'classifications', as: 'classifications', via: [:get, :post]
                end
                match 'classification_trees', to: 'classification_trees#index', as: 'classification_trees', via: [:get, :post]
                match 'classification_trees/:id', to: 'classification_trees#show', as: 'classification_tree', via: [:get, :post]

                match 'collections', to: 'watch_lists#index', as: 'collections', via: [:get, :post]
                match 'collections/:id', to: 'watch_lists#show', as: 'collection', via: [:get, :post]

                match 'users', to: 'users#index', as: 'users', via: [:get, :post]

                scope 'external_sources/:external_source_id' do
                  resources :things, only: [:create, :update, :destroy], controller: :external_systems, path: '', param: :external_key
                end
              end
            end
          end
          if DataCycleCore.main_config.dig(:api, :v4, :enabled)
            namespace :v4 do
              scope path: '(/:api_subversion)' do
                match 'things/deleted', to: 'contents#deleted', as: 'contents_deleted', via: [:get, :post]
                match 'things/select(/:uuids)', to: 'contents#select', as: 'contents_select', via: [:get, :post]

                match 'things', to: 'things#index', via: [:get, :post] if Rails.env.local?
                match 'things/:id', to: 'things#show', as: 'thing', via: [:get, :post]

                # must stay above the greedy 'things/:id/:timeseries' route below, which would
                # otherwise resolve these paths as a timeseries attribute named external_connections
                post 'things/:id/external_connections', to: 'external_connections#create', as: 'thing_external_connections'
                # needs an explicit name: an unnamed route inside the namespace falls back to the
                # namespace-derived name (api_v4) and would steal it from external_systems#create
                delete 'things/:id/external_connections', to: 'external_connections#destroy', as: 'remove_thing_external_connections'
                patch 'things/:id/external_connections/promote', to: 'external_connections#promote', as: 'promote_thing_external_connections'
                patch 'things/:id/external_connections/demote', to: 'external_connections#demote', as: 'demote_thing_external_connections'

                get 'things/:id/duplicates', to: 'duplicates#index', as: 'thing_duplicates'
                post 'things/:id/duplicates', to: 'duplicates#create', as: 'mark_thing_duplicates'
                post 'things/:id/duplicates/:duplicate_id/merge', to: 'duplicates#merge', as: 'merge_thing_duplicates'
                post 'things/:id/duplicates/:duplicate_id/false_positive', to: 'duplicates#false_positive', as: 'false_positive_thing_duplicates'

                match 'things/:id/:timeseries(/:format)', to: 'things#timeseries', as: 'thing_timeseries', via: [:get, :post]

                match 'universal(/:id)', to: 'universal#show', as: 'universal', via: [:get, :post]

                match 'concept_schemes', to: 'classification_trees#index', via: [:get, :post]
                match 'concept_schemes/:id', to: 'classification_trees#show', as: 'concept_scheme', via: [:get, :post]

                resources :concept_schemes, only: [], controller: :classification_trees do
                  match 'concepts(/:classification_id)', on: :member, action: 'classifications', as: 'classifications', via: [:get, :post]
                end

                post 'endpoints', to: 'stored_filters#create'
                get 'endpoints', to: 'stored_filters#index', as: nil
                match 'endpoints/:id/things(/:content_id)', to: 'contents#index', as: 'stored_filter_things', via: [:get, :post]
                match 'endpoints/:id/suggest', to: 'contents#typeahead', as: 'typeahead', via: [:get, :post]
                match 'endpoints/:id/suggest_by_title', to: 'contents#typeahead_by_title', as: 'typeahead_by_title', via: [:get, :post]
                match 'endpoints/:id/download', to: 'downloads#endpoint', as: 'download_endpoint', via: [:get, :post]
                match 'endpoints/:id/facets/externalSystems', to: 'external_systems#facets', as: 'external_systems_facets', via: [:get, :post]
                match 'endpoints/:id/facets/:classification_tree_label_id(/:classification_id)', to: 'classification_trees#facets', as: 'facets', via: [:get, :post]
                match 'endpoints/:id/statistics/:attribute(/:format)', to: 'contents#statistics', as: 'statistics', via: [:get, :post]
                match 'endpoints/:id(/:content_id)', to: 'contents#index', as: 'stored_filter', via: [:get, :post]
                match 'endpoints/:id/:content_id/elevation_profile(/:format)', to: 'contents#elevation_profile', as: 'content_elevation_profile', via: [:get, :post]
                match 'endpoints/:id/:content_id/download', to: 'downloads#thing', as: 'download_thing', via: [:get, :post]
                match 'endpoints/:id/:content_id/:timeseries(/:format)', to: 'contents#timeseries', as: 'content_timeseries', via: [:get, :post]

                post 'collections/create', to: 'watch_lists#create'
                resources :collections, only: [], controller: :watch_lists do
                  post '/add_item(/:thing_id)', action: :add_item, on: :member, as: :add_item
                  post '/remove_item(/:thing_id)', action: :remove_item, on: :member, as: :remove_item
                  get :download_and_reset, on: :member
                end
                match 'collections', to: 'watch_lists#index', via: [:get, :post]
                match 'collections/:id', to: 'watch_lists#show', as: 'collection', via: [:get, :post]

                namespace :authentication, path: :auth do
                  post :login, defaults: { warden_strategy: 'email_password' }
                  post :renew_login
                  get :check_credentials, defaults: { sl: '1' }
                  post :logout
                end

                resources :data_links, path: :external_links, only: [:create]

                namespace :users do
                  post :create
                  match '/update', action: :update, via: [:patch, :put]
                  match '/', action: :index, via: [:get, :post]
                  post :password
                  match '/password', action: :change_password, via: [:patch, :put]
                  post :resend_confirmation
                  match '/confirm', action: :confirm, via: [:patch, :put]
                  match '/search', action: :search, via: [:get, :post]
                  match '/:id', action: :show, as: :user, via: [:get, :post]
                  # stays below '/update', '/password' and '/confirm', which would otherwise
                  # resolve as an :id here
                  match '/:id', action: :update_by_id, via: [:patch, :put]
                end

                scope 'external_sources/:external_source_id', constraints: { external_source_id: %r{[^/]+} } do
                  match '/:external_key/timeseries(/:attribute)', via: [:put, :patch], to: 'external_systems#timeseries', as: 'external_source_timeseries_bulk'
                  patch '/demote', to: 'external_systems#demote'
                  match '/:external_key/:attribute(/:format)', via: [:put, :patch], to: 'external_systems#timeseries', as: 'external_source_timeseries'
                  match '/concepts(/:external_key)', via: [:get, :post], to: 'classification_trees#by_external_key', as: 'classification_trees_by_external_key'
                  match '/things/select(/:external_keys)', to: 'contents#select_by_external_keys', as: 'things_select_by_external_key', via: [:get, :post]
                  match '/:external_key', via: [:get, :post], to: 'external_systems#show', as: 'external_sources'
                  post '', to: 'external_systems#create'
                  match '(/:external_key)', via: [:put, :patch], to: 'external_systems#update', as: 'external_sources_update'
                  delete '(/:external_key)', to: 'external_systems#destroy', as: 'external_sources_delete'
                  match '/search/availability', via: [:get, :post], to: 'external_systems#search_availability', as: 'external_source_search_availability'
                  match '/search/additional_service', via: [:get, :post], to: 'external_systems#search_additional_service', as: 'external_source_search_additional_service'
                  match '/facets/locations/:type/', via: [:get, :post], to: 'external_systems#facets_feratel_locations', as: 'external_source_facets_feratel_locations'
                end

                get 'external_systems/:external_system_id/things/(:ids)', to: 'external_systems_export#show'
              end
            end
          end
          namespace :config do
            resources :common, only: [] do
              match '/', action: :index, on: :collection, via: [:get, :post]
            end
            resources :schema, only: [] do
              match '/:template_name', action: :show, on: :collection, as: :show, via: [:get, :post]
              match '/', action: :index, on: :collection, via: [:get, :post]
            end
            resources :feature, only: [] do
              match '/', action: :index, on: :collection, via: [:get, :post]
            end
            get 'openapi', to: 'openapi#index'
            # RDF schema of the instance (#50196): ontology (RDFS/OWL), SHACL shapes
            # and the JSON-LD @context as separate endpoints. ontology/shapes are
            # content-negotiated via a format extension (.ttl/.jsonld/.rdf/.nt).
            get 'rdf/ontology', to: 'rdf#ontology'
            get 'rdf/shapes', to: 'rdf#shapes'
            get 'rdf/context', to: 'rdf#context'
          end

          if DataCycleCore::Feature['Translate']&.enabled?
            namespace :translate do
              match '/text', to: 'translate#translate_text', via: [:get, :post]
              # match '/thing/:id', to: 'translate#translate_thing', via: [:get, :post]
            end
          end
        end
      end

      if DataCycleCore.main_config.dig(:sync_api, :enabled)
        defaults format: :json do
          namespace :sync_api do
            if DataCycleCore.main_config.dig(:sync_api, :v1, :enabled)
              namespace :v1 do
                match 'things/deleted', to: 'contents#deleted', as: 'contents_deleted', via: [:get, :post]
                match 'things/select(/:uuids)', to: 'contents#select', as: 'contents_select', via: [:get, :post]

                match 'things', to: 'contents#index', as: 'contents_index', via: [:get, :post]
                match 'things/:id', to: 'contents#show', as: 'content_show', via: [:get, :post]

                match 'endpoints/:id/things(/:content_id)', to: 'contents#index', as: 'stored_filter_things', via: [:get, :post]
                match 'endpoints/:id(/:content_id)', to: 'contents#index', as: 'stored_filter', via: [:get, :post]

                match 'collections', to: 'watch_lists#index', via: [:get, :post]
                match 'collections/:id', to: 'watch_lists#show', as: 'collection', via: [:get, :post]

                match 'concept_schemes', to: 'concept_schemes#index', as: :concept_scheme_index, via: [:get, :post]
                match 'concept_schemes/:id', to: 'concept_schemes#show', as: :concept_scheme_show, via: [:get, :post]
                match 'concept_schemes/:id/concepts', to: 'concept_schemes#concepts', as: :concept_scheme_concept, via: [:get, :post]
              end
            end
          end
        end
      end

      defaults format: :pbf do
        namespace :mvt do
          namespace :v1 do
            scope path: '(/:api_subversion)' do
              match 'endpoints/:id/:z/:x/:y', to: 'contents#index', via: [:get, :post]
              match 'endpoints/:id', to: 'contents#index', defaults: { bbox: true }, via: [:get, :post]
              match 'things/select/:z/:x/:y(/:uuids)', to: 'contents#select', as: 'contents_select', via: [:get, :post]
              match 'things/select(/:uuids)', to: 'contents#select', defaults: { bbox: true }, as: 'contents_select_bbox', via: [:get, :post]
              match 'things/:id/:z/:x/:y', to: 'contents#show', via: [:get, :post]
              match 'concepts/select/:uuids/:z/:x/:y', to: 'classification_trees#select', as: 'concepts_select', via: [:get, :post]
              match 'concepts/select/:uuids', to: 'classification_trees#select', defaults: { bbox: true }, as: 'concepts_select_bbox', via: [:get, :post]
            end
          end
        end
      end

      defaults format: :xml do
        namespace :xml do
          namespace :v1 do
            scope path: '(/:api_subversion)' do
              type_regexp = Regexp.new('organizations|persons|events|places|products|media_objects|creative_works')
              get 'endpoints/:id(/:type)(/:content_id)', to: 'contents#index', constraints: { type: type_regexp }, as: 'stored_filter'

              resources(:organizations, :persons, :events, :places, :products, :media_objects, :creative_works, only: [:index, :show])
              resources :things, only: [:index, :show]

              get 'contents/search(/:type)', to: 'contents#index', constraints: { type: type_regexp }, as: 'contents_search'

              # probably kill later
              resources :classification_trees, only: [:index, :show] do
                get 'classifications(/:classification_id)', on: :member, action: 'classifications', as: 'classifications'
              end

              resources :collections, only: [:index, :show], controller: :watch_lists
            end
          end
        end
      end

      if DataCycleCore.main_config.dig(:webdav, :enabled)
        defaults format: :xml do
          namespace :webdav do
            if DataCycleCore.main_config.dig(:webdav, :v1, :enabled)
              namespace :v1 do
                scope path: '(/:api_subversion)' do
                  match 'endpoints/:id/things/:file_name(.:extention)', to: 'contents#show', via: :propfind, as: 'contents_show'
                  get 'endpoints/:id/things/:file_name(.:extention)', to: 'contents#download'
                  match 'endpoints/:id/(things)', to: 'contents#index', via: :propfind, as: 'contents_index'
                  get 'endpoints/:id/(things)', to: 'contents#show_collection'
                  match 'endpoints/*whatever', to: 'contents#options', via: :options
                end
              end
            end
          end
        end
      end
    end

    namespace :object_browser do
      post :show
      post :details
      post :find
      post :render_in_overlay
    end

    resources :publications, only: :index do
      post '/', on: :collection, action: :index
    end
  end

  if DataCycleCore.main_config.dig(:api, :enabled) && DataCycleCore.main_config.dig(:webdav, :enabled)
    match '/', to: 'webdav/v1/contents#options', via: [:options] # Microsoft Explorer is weired
  end

  authenticate do
    post :add_filter, controller: :application
    post :add_tag_group, controller: :application
    match :remote_render, controller: :application, via: [:get, :post]
    get :holidays, controller: :application
  end

  get :reload_required, controller: :application
end
