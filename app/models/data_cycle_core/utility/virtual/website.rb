# frozen_string_literal: true

module DataCycleCore
  module Utility
    module Virtual
      module Website
        class << self
          # The relations a Website's navigation tree is built from: the embedded properties that hold a
          # navigation element (main_menu, footer_menu, submenu), read from the templates so that a menu a
          # schema adds needs no change here. Matched by API type, as the legacy SiteNavigationChildElement
          # is published as a SiteNavigationElement.
          #
          # @return [Array<String>] the relation names, alphabetically
          def menu_relations
            # looked up before the scan: cached_schema_scan raises ThreadError when nested, its lock is not reentrant
            navigation_templates = DataCycleCore::ThingTemplate.template_names_for_api_type('SiteNavigationElement')

            DataCycleCore::ThingTemplate.cached_schema_scan(:website_menu_relations) do
              sql = <<~SQL.squish
                SELECT DISTINCT properties.key
                FROM thing_templates
                  CROSS JOIN LATERAL jsonb_each(thing_templates.schema -> 'properties') properties(key, value)
                WHERE properties.value ->> 'type' = 'embedded'
                  AND (properties.value -> 'template_name') ?| ARRAY[:navigation_templates]::text[]
                ORDER BY properties.key
              SQL

              ActiveRecord::Base.connection
                .select_values(ActiveRecord::Base.send(:sanitize_sql_array, [sql, { navigation_templates: }]))
                .freeze
            end
          end

          # Generates a slugified path by traversing parent webpages via 'linked_thing' and the menu_relations.
          # Uses a recursive CTE to build the path from the current webpage up to the parent Website. A page
          # linked from both the main and the footer menu (e.g. an imprint) gets its main_menu path.
          #
          # @param content [DataCycleCore::Thing] The webpage content to generate the path for
          # @return [String, nil] The slugified path (e.g., '/parent/child/page') or nil if not found
          # @example YAML schema configuration
          #   :dc_slugified_path:
          #     :type: string
          #     :virtual:
          #       :module: Website
          #       :method: slugified_path
          def slugified_path(content:, **_args)
            sql = <<~SQL.squish
              WITH recursive base AS (
                SELECT cc.content_a_id,
                  cc.relation_a AS relation,
                  ARRAY [cc.content_b_id] AS "path",
                  ARRAY [cc.content_b_id] AS "webpages"
                FROM content_contents cc
                WHERE cc.content_b_id = ?
                  AND cc.relation_a = 'linked_thing'
                UNION
                SELECT cc.content_a_id,
                  cc.relation_a AS relation,
                  base."path" || ARRAY [cc.content_b_id] AS "path",
                  ARRAY [cc2.content_b_id] ||base."webpages" AS "webpages"
                FROM content_contents cc
                  JOIN base ON base.content_a_id = cc.content_b_id
                  LEFT OUTER JOIN content_contents cc2 ON cc2.content_a_id = cc.content_a_id
                  AND cc2.relation_a = 'linked_thing'
                WHERE cc.relation_a IN (?)
                  AND cc.content_a_id <> ALL(base."path")
              )
              SELECT base.content_a_id AS id,
                array_remove("webpages", NULL) AS "webpages"
              FROM base
                JOIN things ON things.id = base.content_a_id
              WHERE things.template_name = 'Website'
              ORDER BY base.relation = 'main_menu' DESC
            SQL

            sanitized_sql = ActiveRecord::Base.send(:sanitize_sql_array, [sql, content.id, menu_relations])
            path_ids = ActiveRecord::Base.connection.select_all(sanitized_sql).cast_values.first
            return if path_ids.nil?

            ancestors = DataCycleCore::Thing.where(id: path_ids.flatten.uniq, template_name: 'Webpage').preload(:translations).index_by(&:id)
            full_path = Array.wrap(path_ids[0]) + Array.wrap(path_ids[1])
            path = []

            full_path.each do |id|
              thing = ancestors[id]
              next if thing.nil?

              path << thing.try(:name)&.to_slug
            end

            path.compact_blank.join('/').prepend('/')
          rescue ActiveRecord::RecordNotFound
            nil
          end
        end
      end
    end
  end
end
