# frozen_string_literal: true

module DataCycleCore
  module ConceptSchemeExtensions
    # Set-based writes of a whole scheme: one statement per import run instead of a model write per
    # concept, for callers that identify a concept by an external key pair - BulkImportByPath takes a
    # full path of names. add_missing_descriptions writes the schemes' own descriptions the same way.
    module BulkImport
      extend ActiveSupport::Concern

      class_methods do
        # Adds the locales a live scheme's description lacks and never overwrites a maintained one, the
        # rule do_concepts_sql applies to a concept's translations with add_missing.
        #
        # @param schemes [Array<Hash>] :external_key and :external_system_id, which identify the scheme,
        #   and :description_i18n
        def add_missing_descriptions(schemes)
          rows = schemes.select { |scheme| scheme[:description_i18n].present? }
          return if rows.empty?

          sql = <<~SQL.squish
            UPDATE concept_schemes
            SET description_i18n = data.description_i18n || concept_schemes.description_i18n, updated_at = NOW()
            FROM (VALUES #{Array.new(rows.size, '(?::varchar, ?::uuid, ?::jsonb)').join(', ')}) AS data(external_key, external_system_id, description_i18n)
            WHERE concept_schemes.external_key = data.external_key
              AND concept_schemes.external_system_id IS NOT DISTINCT FROM data.external_system_id
              AND concept_schemes.description_i18n IS DISTINCT FROM (data.description_i18n || concept_schemes.description_i18n)
          SQL

          values = rows.flat_map { |row| [row[:external_key], row[:external_system_id], row[:description_i18n].to_json] }

          connection.exec_update(sanitize_sql_array([sql, *values]))
        end
      end

      # @param attributes [Array<Hash>] rows of :external_key, :parent_external_key, :name/:name_i18n
      #   and optionally :description(_i18n), :uri, :order_a, :internal, :assignable,
      #   :external_system_id (defaults to this scheme's)
      def insert_all_external_concepts(attributes)
        import_external_concepts(attributes, add_missing: true)
      end

      def upsert_all_external_concepts(attributes)
        import_external_concepts(attributes, upsert: true)
      end

      private

      # A batch whose `broader` links close a cycle - rows naming each other as parents, or a
      # re-import moving a concept below one of its descendants - is rolled back as a whole: the cycle
      # would have neither concept_paths nor collected_concept_contents (Redmine #52535). The tree lock
      # keeps a move running at the same time from closing one together with the batch; the timeout is
      # off before it, so the batch waits for as long as the lock's holder runs.
      #
      # @raise [DataCycleCore::Error::ConceptCycleError]
      def import_external_concepts(attributes, upsert: false, add_missing: false)
        raise ArgumentError, 'attributes must be an array' unless attributes.is_a?(Array)
        raise ArgumentError, 'a concept cannot be its own parent (external_key == parent_external_key)' if attributes.any? { |a| a[:external_key] == a[:parent_external_key] }

        query = insert_all_concepts_sql(attributes, upsert:, add_missing:)
        return if query.nil?

        transaction(joinable: false, requires_new: true) do
          ActiveRecord::Base.connection.exec_query('SET LOCAL statement_timeout = 0;')
          DataCycleCore::Concept.one_tree_change_at_a_time do
            result = ActiveRecord::Base.connection.exec_query(query)
            flagged = ->(flag) { result.filter_map { |row| row['child_id'] if row[flag] } }
            DataCycleCore::Concept.ensure_acyclic!(flagged.call('linked'))
            moved = flagged.call('moved')
            # a new parent writes no concepts row, and updated_at keys the concept's api fragment (skos:broader)
            DataCycleCore::Concept.where(id: moved).update_all(updated_at: Time.zone.now) if moved.present?
            concepts_changed(changed: flagged.call('changed'), renamed: flagged.call('renamed'), moved:)
            result
          end
        end
      end

      def transform_row_data_external(row)
        row = row.with_indifferent_access
        row[:name] = row[:name_i18n].values_at(*I18n.available_locales).compact_blank.first if !row.key?(:name) && row[:name_i18n]&.key?(I18n.locale)
        row[:name_i18n] = { I18n.locale.to_s => row[:name] } if row.key?(:name) && !row.key?(:name_i18n)

        return if row[:name].blank?

        row[:description] = row[:description_i18n].values_at(*I18n.available_locales).compact_blank.first if !row.key?(:description) && row[:description_i18n]&.key?(I18n.locale)
        row[:description_i18n] = { I18n.locale.to_s => row[:description] } if row.key?(:description) && !row.key?(:description_i18n)

        [
          id,
          row[:external_system_id].presence || external_system_id,
          row[:external_key],
          row[:parent_external_key],
          row[:name],
          (row[:name_i18n] || {}).to_json,
          (DataCycleCore::Concept.sanitized_description_i18n(row[:description_i18n]) || {}).to_json,
          row[:uri],
          row[:order_a],
          row.key?(:internal) ? row[:internal] : false,
          row.key?(:assignable) ? row[:assignable] : true
        ]
      end

      def do_concepts_sql(upsert: false, add_missing: false)
        return 'DO NOTHING' unless upsert || add_missing

        name_value = "COALESCE(concepts.name_i18n, '{}'::jsonb) || COALESCE(EXCLUDED.name_i18n, '{}'::jsonb)"
        name_value = "COALESCE(EXCLUDED.name_i18n, '{}'::jsonb) || COALESCE(concepts.name_i18n, '{}'::jsonb)" if add_missing
        description_value = "COALESCE(concepts.description_i18n, '{}'::jsonb) || COALESCE(EXCLUDED.description_i18n, '{}'::jsonb)"
        description_value = "COALESCE(EXCLUDED.description_i18n, '{}'::jsonb) || COALESCE(concepts.description_i18n, '{}'::jsonb)" if add_missing
        uri_value = 'EXCLUDED.uri'
        uri_value = "COALESCE(NULLIF(concepts.uri, ''), #{uri_value})" if add_missing

        set_clauses = [
          "name_i18n = #{name_value}",
          "description_i18n = #{description_value}",
          "uri = #{uri_value}"
        ]
        # Compare the *resulting* value against the current one (not against the incoming,
        # possibly single-locale, EXCLUDED value) so a no-op merge does not rewrite the row
        # and bump updated_at on every re-import.
        where_clauses = [
          "concepts.name_i18n IS DISTINCT FROM (#{name_value})",
          "concepts.description_i18n IS DISTINCT FROM (#{description_value})",
          "concepts.uri IS DISTINCT FROM (#{uri_value})"
        ]

        unless add_missing
          order_value = 'COALESCE(EXCLUDED.order_a, concepts.order_a)'
          set_clauses << "order_a = #{order_value}"
          where_clauses << "concepts.order_a IS DISTINCT FROM (#{order_value})"
        end

        if upsert
          set_clauses << 'concept_scheme_id = EXCLUDED.concept_scheme_id'
          where_clauses << 'concepts.concept_scheme_id IS DISTINCT FROM EXCLUDED.concept_scheme_id'

          if I18n.locale == I18n.default_locale
            set_clauses << 'internal_name = EXCLUDED.internal_name'
            where_clauses << 'concepts.internal_name IS DISTINCT FROM EXCLUDED.internal_name'
          end
        end

        set_clauses << 'updated_at = NOW()'

        <<~SQL.squish
          DO UPDATE SET #{set_clauses.join(', ')}
          WHERE #{where_clauses.join(' OR ')}
        SQL
      end

      def do_concept_links_sql(upsert: false)
        return 'DO NOTHING' unless upsert

        <<~SQL.squish
          DO UPDATE SET parent_id = EXCLUDED.parent_id
          WHERE concept_links.parent_id IS DISTINCT FROM EXCLUDED.parent_id
        SQL
      end

      # changed_concepts and moved_concepts compare the written rows with the rows before the upsert: one
      # statement reads one snapshot, which its own writes do not move. changed covers the columns
      # Concept#webhook_attributes_changed? watches, renamed those #search_attributes_changed? watches,
      # moved a new parent or scheme, which Concept#move_to_scheme refreshes for.
      def insert_all_concepts_sql(attributes, upsert: false, add_missing: false)
        filtered_attributes = attributes.compact_blank
          .filter { |row| row[:external_key].present? && (row[:name].present? || row[:name_i18n].present?) }
        sql_values = filtered_attributes.filter_map { |row| transform_row_data_external(row) }
        return if sql_values.blank?

        sets_internal = filtered_attributes.any? { |row| row.key?(:internal) }
        sets_assignable = filtered_attributes.any? { |row| row.key?(:assignable) }

        <<~SQL.squish
          WITH raw_data(concept_scheme_id, external_system_id, external_key, parent_external_key, internal_name, name_i18n, description_i18n, uri, order_a, internal, assignable) AS (
            VALUES #{Array.new(sql_values.size, '(?::uuid, ?::uuid, ?::varchar, ?::varchar, ?::varchar, ?::jsonb, ?::jsonb, ?::varchar, ?::integer, ?::boolean, ?::boolean)').join(', ')}
          ), data AS (
            SELECT DISTINCT * FROM raw_data
          ), inserted_concepts AS (
            INSERT INTO concepts (concept_scheme_id, external_system_id, external_key, internal_name, name_i18n, description_i18n, uri, order_a, created_at, updated_at#{', internal' if sets_internal}#{', assignable' if sets_assignable})
            (SELECT concept_scheme_id, external_system_id, external_key, internal_name, name_i18n, description_i18n, uri, order_a, NOW(), NOW()#{', internal' if sets_internal}#{', assignable' if sets_assignable} FROM data)
            ON CONFLICT (external_system_id, external_key) WHERE external_key IS NOT NULL
              #{do_concepts_sql(upsert:, add_missing:)}
            RETURNING *
          ), parent_concepts AS (
            SELECT concepts.id, concepts.external_system_id, concepts.external_key
            FROM data
            JOIN concepts ON #{names_concept_sql(:parent_external_key, :concepts)}
            UNION
            SELECT inserted_concepts.id, inserted_concepts.external_system_id, inserted_concepts.external_key
            FROM data
            JOIN inserted_concepts ON #{names_concept_sql(:parent_external_key, :inserted_concepts)}
          ), all_concepts AS (
            SELECT concepts.id, concepts.external_system_id, concepts.external_key
            FROM data
            JOIN concepts ON #{names_concept_sql(:external_key, :concepts)}
            UNION
            SELECT inserted_concepts.id, inserted_concepts.external_system_id, inserted_concepts.external_key
            FROM inserted_concepts
          ), concept_links_data AS (
            SELECT parent_concepts.id parent_id, all_concepts.id child_id
            FROM all_concepts
            JOIN data ON #{names_concept_sql(:external_key, :all_concepts)}
            LEFT OUTER JOIN parent_concepts ON #{names_concept_sql(:parent_external_key, :parent_concepts)}
          ), inserted_concept_links AS (
            INSERT INTO concept_links (parent_id, child_id, link_type)
            (SELECT concept_links_data.parent_id, concept_links_data.child_id, '#{DataCycleCore::ConceptLink::LINK_TYPE_BROADER}' FROM concept_links_data)
            ON CONFLICT (child_id) WHERE link_type = '#{DataCycleCore::ConceptLink::LINK_TYPE_BROADER}'
              #{do_concept_links_sql(upsert:)}
            RETURNING child_id
          ), changed_concepts AS (
            SELECT inserted_concepts.id,
              (previous_concepts.internal_name, previous_concepts.name_i18n)
                IS DISTINCT FROM (inserted_concepts.internal_name, inserted_concepts.name_i18n) AS renamed,
              (previous_concepts.internal_name, previous_concepts.name_i18n, previous_concepts.description_i18n, previous_concepts.uri)
                IS DISTINCT FROM (inserted_concepts.internal_name, inserted_concepts.name_i18n, inserted_concepts.description_i18n, inserted_concepts.uri) AS changed,
              previous_concepts.concept_scheme_id IS DISTINCT FROM inserted_concepts.concept_scheme_id AS moved
            FROM inserted_concepts
            JOIN concepts previous_concepts ON previous_concepts.id = inserted_concepts.id
          ), moved_concepts AS (
            SELECT inserted_concept_links.child_id AS id
            FROM inserted_concept_links
            JOIN concept_links previous_links ON previous_links.child_id = inserted_concept_links.child_id
              AND previous_links.link_type = '#{DataCycleCore::ConceptLink::LINK_TYPE_BROADER}'
          )
          SELECT concept_links_data.*,
            COALESCE(changed_concepts.renamed, FALSE) AS renamed,
            COALESCE(changed_concepts.changed, FALSE) AS changed,
            COALESCE(changed_concepts.moved, FALSE) OR moved_concepts.id IS NOT NULL AS moved,
            inserted_concept_links.child_id IS NOT NULL AS linked
          FROM concept_links_data
          LEFT OUTER JOIN changed_concepts ON changed_concepts.id = concept_links_data.child_id
          LEFT OUTER JOIN moved_concepts ON moved_concepts.id = concept_links_data.child_id
          LEFT OUTER JOIN inserted_concept_links ON inserted_concept_links.child_id = concept_links_data.child_id;
        SQL
          .then { |sql| ActiveRecord::Base.send(:sanitize_sql_array, [sql, *sql_values.flatten(1)]) }
      end

      # Joins a row of `data` to the concept its +data_key+ names. The key compares with `=`, which Postgres
      # can hash, and a row without parent_external_key names no parent. The system compares NULL-safe, as a
      # classifications.yml tree without external_source carries none: on the key as well, IS NOT DISTINCT FROM
      # would compare every row with every concept, 1,190 s for 17,296 rows among 136,369 concepts (Redmine #53359).
      #
      # @param data_key [Symbol] :external_key or :parent_external_key
      # @param concepts [Symbol] the relation of concepts to join
      # @return [String] the join condition
      def names_concept_sql(data_key, concepts)
        "data.#{data_key} = #{concepts}.external_key AND data.external_system_id IS NOT DISTINCT FROM #{concepts}.external_system_id"
      end
    end
  end
end
