# frozen_string_literal: true

module DataCycleCore
  module Filter
    module Sortable
      # The sorts that read a translated table (thing_translations, searches) through locale_join.
      # They are mixed into the same query object as the rest of Sortable, so reflect,
      # query_without_order and sanitized_order_string still resolve.
      module Translated
        TRANSLATION_ALIAS = 'sort_translation'
        SEARCH_ALIAS = 'sort_search'

        # Orders by the content's name, read through locale_join.
        #
        # @param ordering [String] 'ASC' or 'DESC'
        # @return [DataCycleCore::Filter::Search]
        def sort_translated_name(ordering)
          reflect(
            query_without_order
              .joins(locale_join('thing_translations', 'thing_id', 'content', alias_name: TRANSLATION_ALIAS))
              .order(
                sanitized_order_string("#{TRANSLATION_ALIAS}.content ->> 'name'", ordering, true),
                thing[:id].desc
              )
          )
        end
        alias sort_name sort_translated_name

        # Orders by an advanced_search attribute as it is stored, read through locale_join.
        #
        # SECURITY: attribute_path is client input - `advanced_attribute_<path>` from the dashboard's
        # sort parameter (and from the sort_parameters a stored filter saves it in), and
        # `advanced_attribute(<path>)` from the API's - so it reaches the ORDER BY as a quoted literal.
        #
        # @param ordering [String] 'ASC' or 'DESC'
        # @param attribute_path [String] the key in searches.advanced_attributes, e.g. 'start_date'
        # @return [DataCycleCore::Filter::Search]
        def sort_advanced_attribute(ordering, attribute_path)
          order_string = sanitize_sql(["#{SEARCH_ALIAS}.advanced_attributes -> ?", attribute_path.to_s])

          reflect(
            query_without_order
              .joins(locale_join('searches', 'content_data_id', 'advanced_attributes', alias_name: SEARCH_ALIAS))
              .order(
                sanitized_order_string(order_string, ordering, true),
                thing[:id].desc
              )
          )
        end

        # Orders by a numeric advanced attribute. Its value is a JSON array (walk_advanced adds the
        # embedded contents' values), and jsonb compares arrays by length first, so ordering by the
        # array would put [1,2] before [9]: DESC orders by its largest element instead, ASC by its
        # smallest.
        def sort_advanced_attribute_numeric(ordering, attribute_path)
          return self if attribute_path.blank?

          # sanitized_ordering raises on anything but asc/desc, which covers the interpolation.
          aggregate = sanitized_ordering(ordering) == 'desc' ? 'MAX' : 'MIN'
          order_string = sanitize_sql([
                                        "(SELECT #{aggregate}((e)::decimal) FROM jsonb_array_elements(#{SEARCH_ALIAS}.advanced_attributes -> ?) e WHERE jsonb_typeof(e) = 'number')",
                                        attribute_path
                                      ])

          reflect(
            query_without_order
              .joins(locale_join('searches', 'content_data_id', 'advanced_attributes', alias_name: SEARCH_ALIAS))
              .order(
                sanitized_order_string(order_string, ordering, true),
                thing[:id].desc
              )
          )
        end

        private

        # Joins the row of a translated table that a sort reads: the requested language's, or without
        # one (`language: ['all']`, as MCP queries) one row per thing through a LATERAL that prefers
        # the default locale. A join pinned to the default locale would sort contents lacking it
        # last, as NULL, and one without a locale condition would list multilingual contents once
        # per language.
        #
        # The ON clause reads `<alias_name>.<thing_key>` rather than TRUE: Rails counts a string
        # join's table only where a dot follows it, and an ORDER BY naming an uncounted table makes
        # every `includes` eager-load. The alias is never the table's name: AliasTracker does not see
        # a LATERAL's alias, so an eager load of that table would join it a second time
        # (PG::DuplicateAlias). SortableBehaviorTest pins both.
        #
        # @param alias_name [String] the name the ORDER BY reads the row by, e.g. TRANSLATION_ALIAS
        # @return [String] sanitized SQL
        def locale_join(table, thing_key, column, alias_name:)
          return sanitize_sql(["LEFT OUTER JOIN #{table} #{alias_name} ON #{alias_name}.#{thing_key} = things.id AND #{alias_name}.locale = ?", @locale.first]) if @locale&.first.present?

          sanitize_sql([<<~SQL.squish, I18n.default_locale.to_s])
            LEFT OUTER JOIN LATERAL (
              SELECT t.#{thing_key}, t.#{column}
              FROM #{table} t
              WHERE t.#{thing_key} = things.id
              ORDER BY (t.locale = ?) DESC, t.locale
              LIMIT 1
            ) #{alias_name} ON #{alias_name}.#{thing_key} = things.id
          SQL
        end
      end
    end
  end
end
