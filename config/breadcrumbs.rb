# frozen_string_literal: true

# Root crumb
crumb :root do |stored_filter|
  link to_html_string("<i class='fa fa-folder-open-o' aria-hidden='true'></i> #{DataCycleCore.breadcrumb_root_name}"), root_path, authorized: can?(:index, :backend)

  link stored_filter.name, '#', authorized: false if stored_filter.present? && stored_filter.name.present?
end

crumb :exception do |type|
  link to_html_string(exception_title(type)), polymorphic_path("#{type}_exception"), authorized: true
end

# Administration
crumb :admin do
  link to_html_string(t('data_cycle_core.administration', locale: active_ui_locale)), admin_path, authorized: can?(:manage, :dash_board)
end

# Activities
crumb :activities do
  link to_html_string(t('data_cycle_core.activities', locale: active_ui_locale)), admin_activities_path, authorized: can?(:manage, :dash_board)

  parent :admin
end

# Administration
crumb :reports do
  link to_html_string(t('data_cycle_core.reports.root', locale: active_ui_locale)), reports_path, authorized: can?(:manage, :reports)
end

crumb :classifications do
  link to_html_string(t('data_cycle_core.classifications', locale: active_ui_locale)), classifications_path, authorized: can?(:manage, DataCycleCore::Concept)
end

# Default Index Crumb
crumb :index do |type_name|
  link to_html_string("DataCycleCore::#{type_name.classify}".constantize.model_name.human(count: 2, locale: active_ui_locale)), url_for(action: :index, controller: type_name), authorized: can?(:index, "DataCycleCore::#{type_name.classify}".constantize)
end

# Default Show Crumb
crumb :show do |item, title_method, watch_list|
  link to_html_string(item.model_name.human(locale: active_ui_locale), item.try(title_method)), polymorphic_path(item), authorized: can?(:show, item)
  parent :show, watch_list, :name if watch_list.present?
end

# Default Edit Crumbs
crumb :edit do |item, title_method, watch_list|
  link edit_crumb_label, edit_thing_path(item), authorized: can?(:edit, item)
  parent :show, item, title_method, watch_list
end

crumb :edit_from_index do |item, title_method|
  link edit_crumb_label(item.try(title_method)), edit_thing_path(item), authorized: can?(:edit, item)
  parent :index, item.class.table_name
end

crumb :bulk_edit do |item|
  link to_html_string("<i aria-hidden='true' class='fa fa-pencil'></i>#{t('actions.bulk_edit', locale: active_ui_locale).capitalize}"), edit_thing_path(item), authorized: can?(:edit, item)
  parent :show, item, :name
end

# Content Crumbs
crumb :content do |content, watch_list|
  content = content.thing if content.history?

  I18n.with_locale(content.first_available_locale) do
    link to_html_string(content.translated_template_name(active_ui_locale), content.title), thing_path(content, watch_list_id: watch_list), authorized: can?(:show, content)
  end

  if watch_list
    if content.try(:parent).present? && content.parent.try(:watch_lists)&.include?(watch_list)
      parent :content, content.parent, watch_list
    else
      parent :show, watch_list, :name
    end
  elsif content.try(:parent)
    parent :content, content.parent, watch_list
  else
    parent :root
  end
end

crumb :edit_content do |item, watch_list|
  link edit_crumb_label, edit_thing_path(item), authorized: can?(:edit, item)
  parent :content, item, watch_list
end

# Duplicate Merge Crumbs
crumb :merge_content do |item, duplicate, watch_list|
  link to_html_string("<i class='fa fa-code-fork' aria-hidden='true'></i>#{t('duplicate.merge_content', locale: active_ui_locale).capitalize}"), merge_with_duplicate_thing_path(id: item.id, duplicate_id: duplicate.id), authorized: can?(:merge_duplicates, item)
  parent :content, item, watch_list
end

# History Crumbs
crumb :show_history do |item, watch_list|
  link to_html_string("<i aria-hidden='true' class='fa fa-arrows-h'></i>#{t('common.compare', locale: active_ui_locale).capitalize}"), thing_path(item), authorized: can?(:history, item)
  parent :content, item, watch_list
end

crumb :show_compare do |item, watch_list|
  link to_html_string("<i aria-hidden='true' class='fa fa-arrows-h'></i>#{t('common.compare', locale: active_ui_locale).capitalize}"), thing_path(item), authorized: can?(:show, item)
  parent :content, item, watch_list
end

# Publicationcalendar Crumb
crumb :'data_cycle_core/publications' do
  link to_html_string("<i class='fa fa-calendar' aria-hidden='true'></i>#{t('data_cycle_core.publications_calendar', locale: active_ui_locale)}"), publications_path, authorized: can?(:index, :publication)
end

# Stored Filters Crumb
crumb :search_history do
  link to_html_string("<i aria-hidden='true' class='fa fa-search'></i> #{t('data_cycle_core.stored_searches.my_searches', locale: active_ui_locale)}"), stored_filters_path, authorized: can?(:index, DataCycleCore::StoredFilter)
end

crumb :saved_searches do
  link to_html_string("<i aria-hidden='true' class='fa fa-search'></i> #{t('data_cycle_core.stored_searches.my_saved', locale: active_ui_locale)}"), saved_searches_stored_filters_path, authorized: can?(:index, DataCycleCore::StoredFilter)
end

# Documentation
crumb :docs do
  link t('data_cycle_core.docs.root', locale: active_ui_locale), docs_path, authorized: true

  path_segments = (params['path'] || '').split('/')

  (0..(path_segments.length - 1)).each do |i|
    translation_key = (['data_cycle_core', 'docs'] + path_segments[0..i]).join('.')
    translation_key += '.root' if t(translation_key, locale: active_ui_locale).is_a? Hash

    link t(translation_key, default: path_segments[i].to_s, locale: active_ui_locale), docs_with_path(path_segments[0..i]), authorized: true
  end
end

# Developer Guides
crumb :guides do
  link t('data_cycle_core.guides.root', locale: active_ui_locale), guides_path, authorized: true

  path_segments = (params['path'] || '').split('/')

  (0..(path_segments.length - 1)).each do |i|
    translation_key = (['data_cycle_core', 'guides'] + path_segments[0..i]).join('.')
    translation_key += '.root' if t(translation_key, locale: active_ui_locale).is_a? Hash

    link t(translation_key, default: path_segments[i].to_s, locale: active_ui_locale), guides_with_path(path_segments[0..i]), authorized: true
  end
end

# Release Notes
crumb :release_notes do
  link t('data_cycle_core.release_notes.root', locale: active_ui_locale), release_notes_path, authorized: true
end

crumb :release_notes_module do |notes|
  link notes.title, release_notes_module_path(notes.slug), authorized: true

  parent :release_notes
end

# Static
crumb :static do
  path_segments = (params['path'] || '').split('/')

  (0..(path_segments.length - 1)).each do |i|
    translation_key = (['data_cycle_core', 'static'] + path_segments[0..i]).join('.')
    translation_key += '.root' if t(translation_key, locale: active_ui_locale).is_a? Hash

    link t(translation_key, locale: active_ui_locale), static_with_path(path_segments[0..i]), authorized: true
  end
end

crumb :acknowledgments do
  link 'Acknowledgments', acknowledgments_path, authorized: true
end

# Schema
crumb :schema do
  link t('data_cycle_core.schema.root', locale: active_ui_locale), schema_path, authorized: params[:id].present?

  link params[:id], '#', authorized: false if params[:id].present?
end

crumb :edit_user do |item|
  link edit_crumb_label, edit_user_path(item), authorized: can?(:edit, item)

  parent :user, item
end

crumb :user do |item|
  link to_html_string(item.model_name.human(locale: active_ui_locale), item.try(:full_name_or_email)), polymorphic_path(item), authorized: can?(:show, item)

  parent :index, item.class.table_name
end

crumb :permissions do
  link to_html_string(t('data_cycle_core.permissions', locale: active_ui_locale)), permissions_path, authorized: can?(:index, :permissions)
end

# OAuth
crumb :oauth_applications do
  link to_html_string(Doorkeeper::Application.model_name.human(count: 2, locale: active_ui_locale)), oauth_applications_path, authorized: can?(:manage, Doorkeeper::Application)
end

crumb :oauth_application do |application|
  link to_html_string(application.model_name.human(locale: active_ui_locale), application.name), oauth_application_path(application), authorized: can?(:manage, Doorkeeper::Application)

  parent :oauth_applications
end

crumb :new_oauth_application do
  link to_html_string("<i aria-hidden='true' class='fa fa-plus'></i>#{t('actions.new', data: Doorkeeper::Application.model_name.human(locale: active_ui_locale), locale: active_ui_locale)}"), new_oauth_application_path, authorized: can?(:manage, Doorkeeper::Application)

  parent :oauth_applications
end

crumb :edit_oauth_application do |application|
  link edit_crumb_label, edit_oauth_application_path(application), authorized: can?(:manage, Doorkeeper::Application)

  parent :oauth_application, application
end

crumb :oauth_authorized_applications do
  link to_html_string(t('doorkeeper.authorized_applications.index.title', locale: active_ui_locale)), oauth_authorized_applications_path, authorized: true
end
