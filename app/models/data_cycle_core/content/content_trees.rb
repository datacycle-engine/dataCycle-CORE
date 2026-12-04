# frozen_string_literal: true

module DataCycleCore
  module Content
    # The recursive queries over the content_content rows: the contents above a content (it is
    # embedded in or linked from) and the linked and embedded contents below it.
    module ContentTrees
      # The contents that hold this one, directly or through the embedded contents in between: the
      # content a nested block sits in, and every content linking this one.
      #
      # @param embedded [Boolean] true keeps the embedded contents on the way up in the result
      # @return [ActiveRecord::Relation<DataCycleCore::Thing>]
      def related_contents(embedded: false)
        tree_query = <<~SQL.squish
          WITH RECURSIVE content_tree(id) AS (
              SELECT #{content_a_id_column}
              FROM #{content_content_table}
              WHERE #{content_b_id_column} = :id
            UNION ALL
              SELECT #{content_a_id_column}
              FROM #{content_content_table}
              INNER JOIN #{self.class.table_name} ON #{self.class.table_name}.id = #{content_b_id_column}
              INNER JOIN content_tree ON content_tree.id = #{content_b_id_column}
              WHERE #{self.class.table_name}.content_type = :content_type_embedded
          )
          SELECT DISTINCT id FROM content_tree
        SQL

        sanitized_base = ActiveRecord::Base.send(
          :sanitize_sql_array, [
            tree_query,
            { id:, content_type_embedded: ContentRelations::CONTENT_TYPE_EMBEDDED }
          ]
        )
        query = self.class.base_class.where("#{self.class.table_name}.id IN (#{sanitized_base})")
        query = query.where.not(content_type: ContentRelations::CONTENT_TYPE_EMBEDDED) unless embedded
        query
      end

      # Returns all non-embedded contents that directly or transitively depend on this content.
      # Uses recursive query to traverse the dependency tree upward through content_content_links.
      def depending_contents
        raw_sql = <<~SQL.squish
          WITH RECURSIVE content_dependencies AS (
            SELECT content_content_links.content_a_id AS id
            FROM content_content_links
            WHERE content_content_links.content_b_id = :id::UUID
            AND content_content_links.relation IS NOT NULL
            UNION
            SELECT content_content_links.content_a_id AS id
            FROM content_content_links
              JOIN content_dependencies ON content_dependencies.id = content_content_links.content_b_id
            WHERE content_content_links.relation IS NOT NULL
          )
          SELECT content_dependencies.id
          FROM content_dependencies
          WHERE content_dependencies.id != :id::UUID
        SQL

        self.class.base_class
          .where.not(content_type: 'embedded')
          .where("things.id IN (#{ActiveRecord::Base.send(:sanitize_sql_array, [raw_sql, { id: }])})")
      end

      # The contents this one links, other than embedded ones, and everything those link or embed in
      # turn. It does not work for histories: content_content_histories hold thing ids, not
      # thing_history ids.
      #
      # @return [ActiveRecord::Relation<DataCycleCore::Thing>]
      def linked_contents
        tree_query = <<~SQL.squish
          WITH RECURSIVE content_tree(id) AS (
            SELECT #{self.class.table_name}.id as id, array[#{self.class.table_name}.id] as all_things
            FROM #{self.class.table_name}
            INNER JOIN #{content_content_table} ON #{self.class.table_name}.id = #{content_b_id_column}
            WHERE #{content_a_id_column} = :id
            AND #{self.class.table_name}.content_type != :content_type_embedded
          UNION ALL
            SELECT #{self.class.table_name}.id as id, content_tree.all_things||#{self.class.table_name}.id
            FROM #{self.class.table_name}
            INNER JOIN #{content_content_table} ON #{self.class.table_name}.id = #{content_b_id_column}
            INNER JOIN content_tree ON content_tree.id = #{content_a_id_column}
            AND #{self.class.table_name}.id <> ALL (content_tree.all_things)
          )
          SELECT DISTINCT id FROM content_tree
        SQL

        self.class.base_class.where("#{self.class.table_name}.id IN (#{ActiveRecord::Base.send(
          :sanitize_sql_array, [
            tree_query,
            { id:,
              content_type_embedded: ContentRelations::CONTENT_TYPE_EMBEDDED }
          ]
        )})")
      end

      # The embedded contents below this content, nested ones included.
      #
      # @return [ActiveRecord::Relation<DataCycleCore::Thing>]
      def embedded_contents
        embedded_tree
      end

      # The embedded contents below this content that no other content holds: the tree of
      # #embedded_contents, cut off at each block another content holds as well, which drops that
      # block's own embedded contents with it. One parent holding a block under two attributes still
      # counts as one.
      #
      # @param shared_within [String, nil] the id of an external system whose contents, those it is the
      #   primary origin of, do not count as other holders, so a block only they hold as well stays in
      #   the tree; nil counts them all
      # @return [ActiveRecord::Relation<DataCycleCore::Thing>]
      def exclusive_embedded_contents(shared_within: nil)
        other_holders = <<~SQL.squish
          SELECT 1 FROM #{content_content_table} other_parents
          INNER JOIN #{self.class.table_name} other_contents ON other_contents.id = #{content_a_id_column('other_parents')}
          WHERE #{content_b_id_column('other_parents')} = #{self.class.table_name}.id
          AND #{content_a_id_column('other_parents')} <> #{content_a_id_column}
        SQL
        if shared_within.present?
          origin_within = DataCycleCore::ExternalSystemSync.primary.where(external_system_id: shared_within)
            .where('external_system_syncs.syncable_id = other_contents.id').select(1)
          other_holders += " AND NOT EXISTS (#{origin_within.to_sql})"
        end

        embedded_tree("NOT EXISTS (#{other_holders})")
      end

      private

      # The tree behind #embedded_contents, recursive over the content_content rows.
      #
      # @param condition [String, nil] SQL each block of the tree has to meet, besides being embedded,
      #   on the block (+table_name+) and on the content_content row that links it to its parent
      # @param binds [Hash] values for the named placeholders in condition
      # @return [ActiveRecord::Relation<DataCycleCore::Thing>]
      def embedded_tree(condition = nil, **binds)
        condition_sql = "AND #{condition}" if condition.present?
        tree_query = <<~SQL.squish
          WITH RECURSIVE content_tree(id) AS (
            SELECT #{self.class.table_name}.id as id, array[#{self.class.table_name}.id] as all_things
            FROM #{self.class.table_name}
            INNER JOIN #{content_content_table} ON #{self.class.table_name}.id = #{content_b_id_column}
            WHERE #{content_a_id_column} = :id
            AND #{self.class.table_name}.content_type = :content_type_embedded
            #{condition_sql}
          UNION ALL
            SELECT #{self.class.table_name}.id as id, content_tree.all_things||#{self.class.table_name}.id
            FROM #{self.class.table_name}
            INNER JOIN #{content_content_table} ON #{self.class.table_name}.id = #{content_b_id_column}
            INNER JOIN content_tree ON content_tree.id = #{content_a_id_column}
            AND #{self.class.table_name}.id <> ALL (content_tree.all_things)
            AND #{self.class.table_name}.content_type = :content_type_embedded
            #{condition_sql}
          )
          SELECT DISTINCT id FROM content_tree
        SQL

        self.class.base_class.where("#{self.class.table_name}.id IN (#{ActiveRecord::Base.send(
          :sanitize_sql_array, [
            tree_query,
            { **binds,
              id:,
              content_type_embedded: ContentRelations::CONTENT_TYPE_EMBEDDED }
          ]
        )})")
      end

      def content_content_table
        history? ? 'content_content_histories' : 'content_contents'
      end

      def content_a_id_column(table = content_content_table)
        "#{table}.#{history? ? 'content_a_history_id' : 'content_a_id'}"
      end

      def content_b_id_column(table = content_content_table)
        "#{table}.#{history? ? 'content_b_history_id' : 'content_b_id'}"
      end
    end
  end
end
