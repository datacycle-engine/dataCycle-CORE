# frozen_string_literal: true

module DataCycleCore
  module CollectionHelper
    CheckBoxStruct = Struct.new(:value, :text, :checked)

    def get_collection_groups(local_assigns)
      collection_group_index = local_assigns[:collection_group_index] || 0

      if local_assigns[:collection_group].present?
        group_title = local_assigns.dig(:collection_group, 0)
        collections = local_assigns.dig(:collection_group, 1)
        nested = true
      else
        collections = DataCycleCore::WatchList.accessible_by(current_ability).includes(:valid_write_links, :collection_shares, :user).without_my_selection
        collections = collections.fulltext_search(local_assigns[:q]) if local_assigns[:q].present?
        collections = collections.order(updated_at: :desc)
      end

      collection_groups = if DataCycleCore::Feature::CollectionGroup.enabled?
                            collections.group_by { |c| c.full_path_names&.dig(collection_group_index) }
                          else
                            { nil => collections }
                          end

      return collections, collection_groups, collection_group_index + 1, nested, group_title
    end

    def selected_collections?(collections, content_id)
      collections.any? { |c| c.watch_list_data_hashes.any? { |w| w.thing_id == content_id } }
    end

    def bulk_update_types(prop)
      check_boxes = [
        CheckBoxStruct.new('override', t('common.bulk_update.check_box_labels.override', locale: active_ui_locale))
      ]

      type = prop.dig('ui', 'bulk_edit', 'partial') || prop.dig('ui', 'edit', 'partial') || prop.dig('ui', 'edit', 'type') || prop['type']

      return check_boxes if type != 'classification' ||
                            prop.dig('ui', 'edit', 'options', 'multiple').to_s == 'false' ||
                            prop.dig('validations', 'max') == 1

      check_boxes.push(
        CheckBoxStruct.new('add', t('common.bulk_update.check_box_labels.add', locale: active_ui_locale)),
        CheckBoxStruct.new('remove', t('common.bulk_update.check_box_labels.remove', locale: active_ui_locale))
      )
    end

    def bulk_edit_button_title(content_locks, collection)
      return t('common.bulk_update.button.limited', data: DataCycleCore.global_configs[:bulk_update_limit], locale: active_ui_locale) if collection.things.size > DataCycleCore.global_configs[:bulk_update_limit]

      button_html = t('actions.bulk_edit', locale: active_ui_locale)

      return button_html if content_locks.blank?

      button_html += tag.span(tag.br + tag.br + t('common.multiple_content_locks_html', data: content_locks.size, locale: active_ui_locale), id: 'content-lock-multiple', class: "content-locked-text #{'hidden' if content_locks.size < 50}")

      button_html += safe_join(content_locks.map { |cl| tag.span(tag.br + tag.br + tag.i(t('common.content_locked_with_name_html', user: cl.user&.full_name, data: distance_of_time_in_words(cl.locked_for), name: I18n.with_locale(cl.activitiable&.first_available_locale) { cl.activitiable.try(:title) }, locale: active_ui_locale)), id: "content-lock-#{cl.id}", class: "content-locked-text #{'hidden' if content_locks.size >= 50}") })

      button_html
    end

    def render_my_selection(type:, content: nil)
      return if !DataCycleCore::Feature::MySelection.enabled? || current_user&.my_selection.nil?

      current_user.my_selection.clear_if_not_active

      render "data_cycle_core/application/watch_lists/#{type}_link",
             content:,
             watch_list: current_user.my_selection
    end

    # The bookmark icon of a content's watch-list dropdown, marked as DataCycleCore::WatchList.memberships_for
    # says. A page of tiles preloads the memberships of all its contents
    # (FilterConcern#preload_watch_list_memberships); any other content - the detail view's,
    # add_item.js.erb's - asks on its own.
    #
    # @param content [DataCycleCore::Thing]
    # @return [ActiveSupport::SafeBuffer]
    def watch_list_link_icon(content)
      membership = (@watch_list_memberships || {}).fetch(content.id) do
        DataCycleCore::WatchList.memberships_for([content.id], current_ability)[content.id]
      end
      return tag.i(class: 'fa fa-bookmark-o') if membership.nil?

      star = tag.i(class: 'fa fa-star my-collection-star-icon') if membership == :my_selection && DataCycleCore::Feature::MySelection.enabled?

      safe_join([tag.i(class: 'fa fa-bookmark'), star].compact)
    end

    def manual_order_allowed?(mode, language, filters)
      mode == 'list' && Array.wrap(language).include?('all') && filters.blank?
    end

    def watch_list_list_title(watch_list)
      safe_join([
        watch_list.collection_shares.any? ? tag.i(class: 'fa fa-users') : nil,
        tag.span(watch_list.name, class: 'content-title', title: watch_list.name),
        watch_list.api ? tag.span('API', class: 'content-title-api tag hollow') : nil
      ].compact)
    end

    def cached_update_tooltip(stored_search)
      safe_join(
        [
          tag.b(t('data_cycle_core.stored_searches.cache_ttl.rebuild_cache', locale: active_ui_locale)),
          cached_tooltip(stored_search)
        ], '<br>'
      )
    end

    def cached_tooltip(stored_search)
      t(
        'data_cycle_core.stored_searches.cache_ttl.tooltip',
        locale: active_ui_locale,
        time: l(stored_search.cache_updated_at, format: :short),
        interval: distance_of_time_in_words(stored_search.cache_ttl.minutes)
      )
    end
  end
end
