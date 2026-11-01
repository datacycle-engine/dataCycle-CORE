# frozen_string_literal: true

module DataCycleCore
  module Content
    module Attributes
      # Defines typed collection template attributes backed by the content_collection_links association.
      #
      # Mirrors ClassificationAttributes: the setter writes the link rows through JoinRows, and while
      # the attribute is unchanged the getter stays on the memoized query path
      # (Content#get_property_value -> ContentLoader#load_collections).
      #
      # Unlike classifications, a collection value is ordered: each link row carries its position in
      # order_a, the loader sorts by it, so [b, a] and [a, b] are two different values.
      module CollectionAttributes
        include JoinRows

        # Custom ActiveModel type that normalizes collection input to the ordered list of collection ids.
        class CollectionType < VirtualAttributeType
          # Casts ids, Collection records (WatchList / StoredFilter), relations or mixed arrays into
          # unique ids, keeping the order they were given in. Ids are written the way the uuid column
          # hands them back (lowercase, dashed), so 'B549...' and 'b549...' are the same collection.
          #
          # @param value [String, DataCycleCore::Collection, Array, ActiveRecord::Relation, nil] Input value.
          # @return [Array<String>] Unique collection ids in input order.
          # @raise [ArgumentError] for a value that is neither a collection nor a uuid; the link row
          #   would otherwise be saved with a NULL collection_id, which the foreign key lets through.
          def cast(value)
            Array.wrap(value).filter_map { |v| collection_id(v) }.uniq
          end

          private

          def collection_id(value)
            return value.id if value.is_a?(DataCycleCore::Collection)
            return if value.blank?

            DataCycleCore::ContentCollectionLink.type_for_attribute(:collection_id).cast(value) ||
              raise(ArgumentError, "expected a collection or its uuid, got #{value.inspect}")
          end
        end

        # Dynamically defines typed collection attributes for a template subclass. Read-only models
        # (histories) have no content_collection_links to write to and get none: an attribute would
        # also give them a writer, and Content#method_missing already reads their collections.
        #
        # @param klass [Class] Target STI subclass.
        # @param template [DataCycleCore::ThingTemplate] Source template definition.
        # @return [void]
        def define_collection_attributes_for(klass, template)
          return if klass.reflect_on_association(:content_collection_links).nil?

          template.collection_property_names.each do |prop_name|
            define_collection_attribute_for(klass, prop_name)
          end
        end

        private

        def define_collection_attribute_for(klass, prop_name)
          klass.attribute prop_name, CollectionType.new

          klass.define_method(prop_name) do
            return get_property_value(prop_name, properties_for(prop_name)) unless attribute_changed?(prop_name)

            DataCycleCore::Collection.by_ordered_values(self[prop_name])
          end

          define_join_rows_writer(klass, prop_name, association: :content_collection_links, id_column: :collection_id, order_column: :order_a)
        end
      end
    end
  end
end
