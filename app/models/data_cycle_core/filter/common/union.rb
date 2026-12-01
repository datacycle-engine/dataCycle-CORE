# frozen_string_literal: true

module DataCycleCore
  module Filter
    module Common
      module Union
        UNION_FILTER_EXCEPTS = [
          :joins,
          :includes,
          :order,
          :reordering
        ].freeze

        def union_filter_ids(ids = nil)
          filter_query_sql = collection_ids_query(ids)

          return self if filter_query_sql.blank?

          reflect(@query.where(thing[:id].in(Arel.sql(filter_query_sql))))
        end

        def not_union_filter_ids(ids)
          filter_query_sql = collection_ids_query(ids)

          return self if filter_query_sql.blank?

          exclude_thing_ids(filter_query_sql)
        end

        def content_ids(ids = nil)
          return self if ids.blank?

          if Array.wrap(ids).all?(&:uuid?)
            reflect(@query.where(id: ids))
          else
            reflect(
              @query.where(
                DataCycleCore::Thing::Translation
                .where(slug: ids)
                .where(thing[:id].eq(thing_translations[:thing_id]))
                .select(1)
                .arel.exists
              )
            )
          end
        end

        def not_content_ids(ids = nil)
          return self if ids.blank?

          if Array.wrap(ids).all?(&:uuid?)
            reflect(@query.where.not(id: ids))
          else
            reflect(
              @query.where.not(
                DataCycleCore::Thing::Translation
                .where(slug: ids)
                .where(thing[:id].eq(thing_translations[:thing_id]))
                .select(1)
                .arel.exists
              )
            )
          end
        end

        def filter_ids(ids = nil)
          filter_query_sql = filter_ids_query(ids)
          return self if filter_query_sql.blank?

          reflect(
            @query.where(thing[:id].in(Arel.sql(filter_query_sql)))
          )
        end

        def not_filter_ids(ids = nil)
          filter_query_sql = filter_ids_query(ids)
          return self if filter_query_sql.blank?

          exclude_thing_ids(filter_query_sql)
        end

        def watch_list_ids(ids = nil)
          filter_query_sql = watch_list_ids_query(ids)
          return self if filter_query_sql.blank?

          reflect(
            @query.where(thing[:id].in(Arel.sql(filter_query_sql)))
          )
        end

        def not_watch_list_ids(ids = nil)
          filter_query_sql = watch_list_ids_query(ids)
          return self if filter_query_sql.blank?

          exclude_thing_ids(filter_query_sql)
        end

        def union_filter(filters = [])
          filters = filters.map { |f| f.select(:id).except(*UNION_FILTER_EXCEPTS).to_sql }.compact_blank

          return self if filters.blank?

          reflect(
            @query.where(thing[:id].in(Arel.sql(filters.join(' UNION '))))
          )
        end

        private

        def watch_list_ids_query(ids)
          return if ids.blank?

          watch_lists = ids.all?(DataCycleCore::WatchList) ? ids : DataCycleCore::WatchList.where(id: ids).to_a

          subquery = DataCycleCore::WatchListDataHash.except(*UNION_FILTER_EXCEPTS)
          subquery = subquery.select(:thing_id)

          return subquery.where('1 = 0').to_sql if watch_lists.blank?

          subquery.where(watch_list_id: watch_lists.pluck(:id).uniq).to_sql
        end

        def filter_ids_query(ids)
          return if ids.blank?

          filters = ids.all?(DataCycleCore::StoredFilter) ? ids : DataCycleCore::StoredFilter.where(id: ids)

          return DataCycleCore::Thing.none.select(:id).to_sql if filters.blank?

          filters.uniq.map { |f|
            f.cached(cached_result).things_nested(locale: @locale)
              .except(*UNION_FILTER_EXCEPTS)
              .select(:id)
              .to_sql
          }.join(' UNION ')
        rescue SystemStackError
          raise DataCycleCore::Error::Filter::FilterRecursionError
        end

        def collection_ids_query(ids)
          return if ids.blank?

          collections = Array.wrap(ids).all?(DataCycleCore::Collection) ? ids : DataCycleCore::Collection.where(id: ids).to_a

          return DataCycleCore::Thing.none.select(:id).to_sql if collections.blank?

          stored_filters = collections.grep(DataCycleCore::StoredFilter)
          watch_lists = collections.grep(DataCycleCore::WatchList)
          queries = []
          queries.push(watch_list_ids_query(watch_lists)) if watch_lists.present?
          queries.push(filter_ids_query(stored_filters)) if stored_filters.present?
          queries.join(' UNION ')
        end

        # NOT EXISTS, not NOT IN: a NOT IN sublink plans as a hashed SubPlan pinned to the things
        # scan, so the planner cannot evaluate it after the selective filters and seq-scans the
        # whole table. NOT EXISTS becomes an anti-join it is free to reorder. The (id) alias
        # normalises the subquery's column, which is `thing_id` for watch lists and `id` for filters.
        # Must stay private: it embeds raw SQL, and a public method of a filter module is a filter a
        # request may name with an attacker-set `v` (Filter::Search.filter_method?).
        def exclude_thing_ids(sql)
          excluded = Arel::Table.new(:excluded_ids)
          derived = Arel::Nodes::TableAlias.new(Arel::Nodes::Grouping.new(Arel.sql(sql)), Arel.sql('excluded_ids(id)'))

          reflect(
            @query.where(
              Arel::SelectManager.new
                .project(Arel.sql('1'))
                .from(derived)
                .where(excluded[:id].eq(thing[:id]))
                .exists
                .not
            )
          )
        end
      end
    end
  end
end
