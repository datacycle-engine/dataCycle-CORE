# frozen_string_literal: true

module DataCycleCore
  class WatchList < Collection
    validates :full_path, presence: true

    has_many :watch_list_data_hashes, dependent: :delete_all
    has_many :things, through: :watch_list_data_hashes, source: :thing

    API_V4_TYPE = 'dc:StaticCollection'

    delegate :translated_locales, to: :things
    alias available_locales translated_locales

    # Counterpart of StoredFilter#unsorted_things: a watch list has no sort parameters, so its
    # association reader is already sort-free. Defined so callers can take a collection of either
    # type without asking which one they got.
    #
    # @return [ActiveRecord::Relation]
    def unsorted_things(**)
      things
    end

    def thing_ids
      clear_thing_cache! if watch_list_data_hashes_changed?
      @thing_ids ||= watch_list_data_hashes.pluck(:thing_id)
    end

    alias thing_ids_nested thing_ids
    # a watch list holds its things directly, so there is no locale or ordering to strip - this lets
    # callers nest either collection type without asking which one they hold.
    def things_nested(**) = things

    def reload(options = nil)
      clear_thing_cache!
      super
    end

    def self.watch_list_data_hashes
      DataCycleCore::WatchListDataHash.where(watch_list_id: pluck(:id))
    end

    # How a content's watch-list icon marks it: :my_selection when one of the lists holding it is the
    # viewer's own "Meine Auswahl", :listed when only other lists hold it, nil when none does. Only lists
    # the ability may access count, and they are counted in SQL: a content can sit in thousands of
    # lists its viewer cannot see, one per call of APIv4 stored_filters#create. A role that may read
    # every list sees other users' "Meine Auswahl" as plain lists.
    #
    # @param thing_ids [Array<String>] the contents to mark
    # @param ability [DataCycleCore::Ability] the viewer's ability
    # @return [Hash{String => Symbol, nil}] every one of thing_ids => its membership
    def self.memberships_for(thing_ids, ability)
      return {} if thing_ids.empty?

      in_own_selection_sql = sanitize_sql_array(['bool_or(collections.my_selection AND collections.user_id = ?)', ability.user&.id])
      in_own_selection = DataCycleCore::WatchListDataHash
        .joins(:watch_list)
        .where(thing_id: thing_ids, watch_list_id: accessible_by(ability).select(:id))
        .group(:thing_id)
        .pluck(:thing_id, Arel.sql(in_own_selection_sql))
        .to_h

      thing_ids.index_with do |id|
        next unless in_own_selection.key?(id)

        in_own_selection[id] ? :my_selection : :listed
      end
    end

    def notify_subscribers(current_user, content_ids, type)
      return if content_ids.blank?

      DataCycleCore::WatchListSubscriberNotificationJob.perform_later(self, current_user, content_ids, type) if subscriptions.except_user_id(current_user.id).exists?
    end

    def self.fulltext_search(q)
      return all if q.blank?

      where('collections.full_path ILIKE ?', "%#{q}%")
    end

    def to_hash
      attributes.except('user_id')
    end

    def clear_if_not_active
      return unless my_selection && !watch_list_data_hashes.exists?(['updated_at >= ?', 12.hours.ago]) && watch_list_data_hashes.present?

      watch_list_data_hashes.clear
    end

    def to_select_option(locale = DataCycleCore.ui_locales.first)
      DataCycleCore::Filter::SelectOption.new(
        id:,
        name: ActionController::Base.helpers.safe_join([
          ActionController::Base.helpers.tag.i(class: 'fa dc-type-icon watch_list-icon'),
          name
        ].compact, ' '),
        html_class: model_name.param_key,
        dc_tooltip: "#{model_name.human(count: 1, locale:)}: #{full_path}",
        class_key: model_name.param_key
      )
    end

    def add_things_from_query(contents_query)
      query = contents_query.is_a?(DataCycleCore::Filter::Search) ? contents_query.query : contents_query
      order_sql = query.arel.orders.map { |o| o.is_a?(String) ? o : o.to_sql }.join(', ')
      order_sql = "ORDER BY #{order_sql}" if order_sql.present?

      result = ActiveRecord::Base.connection.exec_query <<~SQL.squish
        INSERT INTO watch_list_data_hashes (watch_list_id, thing_id, order_a)
        #{query.select("'#{id}', things.id, row_number() over (#{order_sql})").reorder(nil).to_sql}
        ON CONFLICT DO NOTHING
        RETURNING thing_id;
      SQL

      update_column(:updated_at, Time.zone.now)

      result.pluck('thing_id')
    end

    def delete_all_watch_list_data_hashes
      result = ActiveRecord::Base.connection.exec_query <<~SQL.squish
        DELETE FROM watch_list_data_hashes
        WHERE watch_list_data_hashes.watch_list_id = '#{id}'
        RETURNING thing_id;
      SQL

      update_column(:updated_at, Time.zone.now)

      result.pluck('thing_id')
    end

    def update_order_by_array(order_array)
      return if order_array.blank?

      update_column(:updated_at, Time.zone.now)
      update_column(:manual_order, true) unless manual_order

      watch_list_data_hashes
        .where(thing_id: order_array)
        .update_all(['order_a = array_position(ARRAY[?]::uuid[], thing_id)', order_array])
    end

    def path
      Array.wrap(full_path_names) + [name]
    end

    def to_stored_filter
      sort_parameters = if manual_order && persisted?
                          [{ 'm' => 'collection_manual_order', 'v' => id }]
                        else
                          [{ 'm' => 'default' }]
                        end

      StoredFilter.new(
        parameters: [{ 't' => 'watch_list_id', 'v' => id }],
        sort_parameters:,
        linked_stored_filter_id:
      )
    end

    def api_v4_type
      API_V4_TYPE
    end

    private

    def clear_thing_cache!
      remove_instance_variable(:@thing_ids) if instance_variable_defined?(:@thing_ids)
    end
  end
end
