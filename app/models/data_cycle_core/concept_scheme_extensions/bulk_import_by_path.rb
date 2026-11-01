# frozen_string_literal: true

module DataCycleCore
  module ConceptSchemeExtensions
    # The sibling of BulkImport for callers that identify a concept by its full path of names: it
    # creates what a path lacks and never changes a concept that exists.
    module BulkImportByPath
      extend ActiveSupport::Concern

      # @param concept_attributes [Array<Hash>] rows of :path (the names from this scheme downwards)
      #   and optionally :name_i18n, :external_system_id
      def insert_all_concepts_by_path(concept_attributes)
        sql_values = []

        concept_attributes.each do |row|
          value = transform_row_data(row.deep_dup)

          next if value.nil? || sql_values.any? { |sv| sv[3] == value[3] }

          sql_values.push(value)

          value[4].each.with_index(1) do |a_name, i|
            next if a_name == name

            ancestor = transform_row_data({ path: value[4][0...i] })
            sql_values.push(ancestor) if ancestor.present? && sql_values.none? { |sv| sv[3] == ancestor[3] }
          end
        end

        # an empty list would render `VALUES` without a single tuple -- a syntax error, not a no-op
        return if sql_values.blank?

        sql_values.each do |v|
          v[3].reverse!
          v[4].reverse!
        end

        sql = <<~SQL.squish
          WITH raw_data(concept_scheme_id, name_i18n, name, full_path_names, parent_path_names, external_system_id) AS (
            VALUES #{Array.new(sql_values.size, '(?::uuid, ?::jsonb, ?, ARRAY[?]::varchar[], ARRAY[?]::varchar[], ?::uuid)').join(', ')}
          ),
          concept_data AS (
            SELECT DISTINCT ON (raw_data.full_path_names) raw_data.*,
              COALESCE(concepts.id, uuid_generate_v4()) AS concept_id
            FROM raw_data
              LEFT OUTER JOIN concept_paths ON concept_paths.full_path_names = raw_data.full_path_names
              LEFT OUTER JOIN concepts ON concepts.id = concept_paths.id
            ORDER BY raw_data.full_path_names, concepts.id ASC NULLS LAST
          ),
          new_concepts AS (
            INSERT INTO concepts (id, concept_scheme_id, internal_name, name_i18n, external_system_id, created_at, updated_at)
            SELECT concept_data.concept_id,
              concept_data.concept_scheme_id,
              concept_data.name,
              concept_data.name_i18n,
              concept_data.external_system_id,
              NOW(),
              NOW()
            FROM concept_data ON CONFLICT (id) DO NOTHING
          ),
          concept_links_data AS (
            SELECT parent_data.concept_id AS parent_id, concept_data.concept_id AS child_id
            FROM concept_data
              LEFT OUTER JOIN concept_data parent_data ON parent_data.full_path_names = concept_data.parent_path_names
          )
          INSERT INTO concept_links (parent_id, child_id, link_type)
          SELECT concept_links_data.parent_id, concept_links_data.child_id, '#{DataCycleCore::ConceptLink::LINK_TYPE_BROADER}'
          FROM concept_links_data
          ON CONFLICT (child_id) WHERE link_type = '#{DataCycleCore::ConceptLink::LINK_TYPE_BROADER}' DO NOTHING;
        SQL

        ActiveRecord::Base.connection.exec_query(
          ActiveRecord::Base.send(:sanitize_sql_array, [sql, *sql_values.flatten(1)])
        )
      end

      private

      def transform_row_data(row)
        return if row[:path].blank?
        raise 'concept path cannot contain blank values' if row[:path].include?(nil)

        row[:path].unshift(name) if row[:path].first != name
        row[:name] = row[:path].last unless row.key?(:name)
        row[:name] = row.dig(:name_i18n, I18n.locale.to_s) if !row.key?(:name) && row[:name_i18n]&.key?(I18n.locale.to_s)
        row[:name_i18n] = { I18n.locale.to_s => row[:name] } if row.key?(:name) && !row.key?(:name_i18n)

        [
          id,
          row[:name_i18n]&.to_json,
          row[:name],
          row[:path],
          row[:path][...-1],
          row[:external_system_id]
        ]
      end
    end
  end
end
