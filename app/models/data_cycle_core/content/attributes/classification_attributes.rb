# frozen_string_literal: true

module DataCycleCore
  module Content
    module Attributes
      # Defines typed classification template attributes backed by the concept_contents association.
      #
      # The attribute value is the sorted list of concept ids, which the setter writes as
      # concept_contents rows through JoinRows.
      #
      # The read side differs from geo: while the attribute is unchanged, the getter stays on the
      # memoized query path (Content#get_property_value -> ContentLoader#load_classifications) instead
      # of caching the ids. Other instances write the same rows - UpdateTemplateDefaultsJob loads its
      # own Thing.find(id) and sets data_type/schema_types there - and a cached value on this instance
      # would not see that until reload. Only once assigned does the in-memory value win.
      module ClassificationAttributes
        include JoinRows

        # Custom ActiveModel type that normalizes classification input to a sorted list of concept ids.
        class ClassificationType < VirtualAttributeType
          # Casts ids, Concept records, relations or mixed arrays into sorted unique ids.
          # Sorting here is what makes the dirty tracking order-independent: AR compares the
          # cast values with ==, so [b, a] and [a, b] read as the same value.
          #
          # @param value [String, DataCycleCore::Concept, Array, ActiveRecord::Relation, nil] Input value.
          # @return [Array<String>] Sorted unique concept ids.
          def cast(value)
            Array.wrap(value)
              .filter_map { |v| v.is_a?(DataCycleCore::Concept) ? v.id : v.presence }
              .uniq
              .sort
          end
        end

        # Dynamically defines typed classification attributes for a template subclass.
        #
        # @param klass [Class] Target STI subclass.
        # @param template [DataCycleCore::ThingTemplate] Source template definition.
        # @param define_setters [Boolean] Whether to define writers. Disabled for read-only
        #   models (e.g. histories), which have no concept_contents to write to.
        # @return [void]
        def define_classification_attributes_for(klass, template, define_setters: klass.reflect_on_association(:concept_contents).present?)
          template.classification_property_names.each do |prop_name|
            define_classification_attribute_for(klass, prop_name, define_setters:)
          end
        end

        private

        def define_classification_attribute_for(klass, prop_name, define_setters: true)
          klass.attribute prop_name, ClassificationType.new

          # A relation rather than the records, so Concept scopes stay chainable on an assigned value
          # the way they are on the loader's - and so Concept.default_scope orders an assigned value
          # the same way it orders the loader's.
          klass.define_method(prop_name) do
            return get_property_value(prop_name, properties_for(prop_name)) unless attribute_changed?(prop_name)

            DataCycleCore::Concept.where(id: self[prop_name])
          end

          return unless define_setters

          define_join_rows_writer(klass, prop_name, association: :concept_contents, id_column: :concept_id)
        end
      end
    end
  end
end
