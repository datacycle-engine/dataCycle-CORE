# frozen_string_literal: true

module DataCycleCore
  module MasterData
    module Templates
      # [#51679] What a compute depends on: the attributes its :parameters: name, a parameter being a
      # path into the content ('content_location.location') that depends on its first segment, plus
      # the attributes a :condition: of type content looks up (#51643, see docs/generated_attributes.md).
      # A save recomputes a compute when its diff changes one of those.
      #
      # Schema mixins declare a superset for each template to take what it has
      # (copyright_notice_computed names copyright_holder, which only media objects carry), so the
      # import prunes every parameter list to the template's attributes, silently, and rejects a
      # compute left without a dependency the template has: no save after the create could trigger it.
      # The content_computed_properties view reads the same first segment in SQL, for the cross-content
      # dependency tracking.
      module ComputeParameters
        class << self
          # @param parameter [String] a parameter path
          # @return [String] the attribute it depends on
          def attribute_name(parameter)
            parameter.to_s.split('.').first
          end

          # @param definition [Hash, nil] a property definition
          # @return [Array<String>] the attributes its :parameters: name, without duplicates
          def attribute_names(definition)
            Array.wrap(definition&.dig('compute', 'parameters')).map { |parameter| attribute_name(parameter) }.uniq
          end

          # @param definition [Hash, nil] a property definition
          # @return [Array<String>] the attributes its compute reads - parameters and content conditions
          def dependency_names(definition)
            condition_names = Array.wrap(definition&.dig('compute', 'condition'))
              .filter_map { |condition| attribute_name(condition['name']) if condition.is_a?(::Hash) && condition['type'] == 'content' }

            (attribute_names(definition) + condition_names).uniq
          end

          # @param definition [Hash, nil] a property definition
          # @param property_names [Array<String>] the attributes of the template it belongs to
          # @return [Boolean] whether the property carries a compute that reads none of them
          def without_trigger?(definition, property_names)
            definition.is_a?(::Hash) && definition.key?('compute') && !dependency_names(definition).intersect?(property_names)
          end

          # @param definition [Hash, nil] a property definition, changed in place
          # @param property_names [Array<String>] the attributes of the template it belongs to
          # @return [Array<String>] the parameters it removed
          def prune!(definition, property_names)
            parameters = definition.dig('compute', 'parameters') if definition.is_a?(::Hash)
            return [] unless parameters.is_a?(::Array)

            kept, removed = parameters.partition { |parameter| property_names.include?(attribute_name(parameter)) }
            definition['compute']['parameters'] = kept

            removed
          end
        end
      end
    end
  end
end
