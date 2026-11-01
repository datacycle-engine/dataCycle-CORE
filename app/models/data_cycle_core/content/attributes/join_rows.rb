# frozen_string_literal: true

module DataCycleCore
  module Content
    module Attributes
      # Builds the writer of a template attribute whose value is a list of ids, kept as one join row
      # per id that carries the property name as its relation: concept_contents for
      # ClassificationAttributes, content_collection_links for CollectionAttributes. The writer
      # builds and marks those rows in memory, and the Thing's own save writes them through autosave.
      module JoinRows
        private

        # Defines the writer of +prop_name+ on +klass+. The writer reads the original from the rows
        # again on every assignment while none is pending: a save that did not assign the attribute
        # replaces its unread value with [] (changes_applied stores the serialized value), and
        # upsert_content saves an embedded right before its set_data_hash, whose clearing assignment
        # would then compare [] with [] and keep the rows.
        #
        # @param klass [Class] Target STI subclass.
        # @param prop_name [String] Property name, also the relation of its rows.
        # @param association [Symbol] has_many association holding the rows.
        # @param id_column [Symbol] Column holding the id.
        # @param order_column [Symbol, nil] Column holding a row's position, for a value whose order
        #   counts; without it the ids are unordered.
        # @return [void]
        def define_join_rows_writer(klass, prop_name, association:, id_column:, order_column: nil)
          relation_name = prop_name.to_s

          klass.define_method(:"#{prop_name}=") do |value|
            rows = send(association).select { |row| row.relation == relation_name }
            seed_original(prop_name) do
              stored_rows = rows.reject(&:marked_for_destruction?)
              stored_rows = stored_rows.sort_by { |row| row[order_column] || Float::INFINITY } if order_column
              stored_rows.pluck(id_column)
            end

            new_ids = type_for_attribute(prop_name).cast(value)
            return if self[prop_name] == new_ids

            self[prop_name] = new_ids
            rows.each { |row| row.mark_for_destruction if new_ids.exclude?(row[id_column]) }
            kept_rows = rows.reject(&:marked_for_destruction?).index_by { |row| row[id_column] }

            new_ids.each_with_index do |id, index|
              row = kept_rows[id] || send(association).build(id_column => id, relation: relation_name)
              row[order_column] = index if order_column
            end
          end
        end
      end
    end
  end
end
