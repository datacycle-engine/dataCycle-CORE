# frozen_string_literal: true

module DataCycleCore
  module MasterData
    module Templates
      class TemplateTransformer
        include Extensions::Overlay
        include Extensions::Generated
        include Extensions::LinkedInText
        include MixinResolutionPolicy

        attr_reader :template, :mixin_paths, :linked_to_text_keys, :api_schema_types, :pruned_parameters

        def initialize(template:, content_set: nil, mixins: nil)
          @template = template.with_indifferent_access
          @content_set = content_set
          @mixins = mixins
          @mixin_paths = []
          @errors = []
          @error_path = "#{@content_set}.#{@template[:name]}"
          @api_schema_types = []
          @pruned_parameters = {}
        end

        # Merges base templates into a template, using inheritance, in order.
        #
        # @param template [Hash] the template definition to extend
        # @param templates [Array<Hash>] available templates to extend from
        # @return [Hash] the template with base templates merged
        # @raise [TemplateError] if a base template is missing
        def self.merge_base_templates(template:, templates:)
          return template unless template.key?(:extends)

          Array.wrap(template[:extends]).each do |extends_name|
            base_template = templates.find { |v| v[:name] == extends_name }

            raise TemplateError.new('extends'), "BaseTemplate missing for #{extends_name}" if base_template.blank?

            base_data = base_template[:data].deep_dup
            base_data.except!(:abstract) unless template[:name] == extends_name
            template = base_data.deep_merge(template.except(:extends))
          end

          template
        end

        # Transforms the template by resolving mixins, applying configurations, and generating schema types.
        #
        # @return [Array<Hash, Array>] tuple of [transformed_template, errors]
        def transform
          return @template, @errors if @transform_properties == false

          @template[:boost] = @template[:boost]&.to_i || 1
          (@template[:features] ||= {}).deep_merge!(main_config_property(:features))
          @template[:properties] = transform_properties
          @template[:api] = main_config_property(:api).presence || @template[:api].presence || {}

          @mixin_paths.uniq! { |v| v.split('=>')&.first }

          generate_api_schema_types!

          return @template, @errors
        end

        private

        def main_config_property(key)
          DataCycleCore.main_config.dig(:templates, @content_set, @template[:name], key) || {}
        end

        def transform_properties
          new_properties = replace_mixin_properties(@template[:properties])

          new_properties.deep_merge!(main_config_property(:properties))

          add_overlay_properties!(new_properties)
          add_linked_in_text_properties!(new_properties)
          post_process_properties!(new_properties)

          new_properties
        end

        def replace_mixin_properties(props, additional_attributes = {}, additional_path = [])
          properties = ActiveSupport::HashWithIndifferentAccess.new

          props&.each do |key, value|
            if value.nil?
              properties.delete(key)
            elsif value[:type] == 'mixin'
              properties.merge!(replace_mixin_property(key, value[:name].to_sym, value.except(:name, :type), additional_path), &deep_reverse_merge)
            else
              properties.deep_merge!({ key => value&.merge(additional_attributes) })
            end
          end

          properties.deep_reject! { |_, v| v.nil? }
          properties
        end

        def deep_reverse_merge
          ->(_, v1, v2) { v1.is_a?(::Hash) && v2.is_a?(::Hash) ? v1.merge(v2, &deep_reverse_merge) : v1 }
        end

        def replace_mixin_property(key, property_name, additional_attributes, additional_path = [])
          mixin = select_best_candidate(@mixins&.dig(property_name), include_content_set: @content_set)
          if mixin.nil?
            @errors.push("properties.#{key} => mixin for #{property_name} not found!")
            return {}
          end

          resolved_properties = mixin[:properties] || {}

          return {} if resolved_properties.blank?

          record_mixin_path(key, mixin)

          replace_mixin_properties(resolved_properties, additional_attributes, additional_path + [key])
        end

        def record_mixin_path(key, mixin)
          @mixin_paths.unshift("#{@content_set}.#{key} => #{mixin[:path]}")
        end

        # The steps that need the template's properties complete - mixins resolved, overlay and
        # linked-in-text siblings added. Order matters twice: no features.generated marker may point at
        # a property a :condition: dropped, and the pruning has to see what every other step added or
        # dropped, contributor_generated only existing once add_generated_properties! injected it.
        #
        # @param properties [ActiveSupport::HashWithIndifferentAccess] the template's properties, changed in place
        def post_process_properties!(properties)
          return properties if properties.blank?

          resolve_computed_params_path!(properties)
          hide_inverse_linked_in_edit_mode!(properties)
          filter_conditional_properties!(properties)
          add_classification_api_name!(properties)
          add_generated_properties!(properties)
          prune_computed_parameters!(properties)

          properties
        end

        # [#51679] Drops the :parameters: naming an attribute this template lacks (ComputeParameters) and
        # keeps them in pruned_parameters, by property, for TemplateValidator to name where it reports a
        # compute this leaves without a trigger. TemplateImporter adds some properties only after the
        # transform - linked_to_text, belongs_to_aggregate, reusable, external_key, dummy - so a compute
        # cannot rely on naming one of those.
        #
        # @param properties [ActiveSupport::HashWithIndifferentAccess] the template's properties, changed in place
        # @return [void]
        def prune_computed_parameters!(properties)
          property_names = properties.keys.map(&:to_s)

          properties.each do |key, definition|
            removed = ComputeParameters.prune!(definition, property_names)
            @pruned_parameters[key.to_s] = removed if removed.present?
          end
        end

        def resolve_computed_params_path!(properties)
          properties.filter { |_k, prop| prop&.dig(:compute, :parameters_path).present? }.each_value do |value|
            value[:compute][:parameters] = []

            Array.wrap(value[:compute].delete(:parameters_path)).each do |path|
              value[:compute][:parameters].concat(Array.wrap(@template.dig(*path.split('.'))))
            end
          end
        end

        def hide_inverse_linked_in_edit_mode!(properties)
          properties.filter { |_k, prop| prop&.dig(:link_direction) == 'inverse' }.each_value do |value|
            value[:visible] = Extensions::Visible::VISIBILITIES.keys.except('edit') unless value.key?(:visible)
          end
        end

        def filter_conditional_properties!(properties)
          properties.reject! do |k, prop|
            prop&.key?(:condition) && !allowed_property?(key: k, property: prop, properties:)
          end
        end

        def add_classification_api_name!(properties)
          properties.filter { |_k, prop| prop&.dig(:type) == 'classification' }.each_value do |prop|
            next if prop.dig(:api, :v4, :partial).present? ||
                    prop.dig(:api, :partial).present? ||
                    prop.dig(:api, :v4, :name).present? ||
                    prop.dig(:api, :name).present?

            prop[:api] ||= {}
            prop[:api][:v4] ||= {}
            prop[:api][:v4][:name] ||= 'dc:classification'
          end
        end

        def keys_from_parameters(property)
          return [] if property.blank?

          property.dig(:compute, :parameters).presence ||
            property.dig(:default_value, :parameters).presence ||
            property.dig(:virtual, :parameters).presence
        end

        def allowed_property?(key:, property:, properties:)
          property[:condition].blank? || property.delete(:condition).all? do |cond_key, value|
            if respond_to?(:"condition_#{cond_key}", true)
              send(:"condition_#{cond_key}", key:, property:, value:, properties:)
            else
              @errors.push("#{@error_path}.properties.#{key}.condition.#{cond_key} => method not found!")
            end
          end
        end

        def condition_parameters_exist?(property:, properties:, **)
          keys = keys_from_parameters(property)

          return true if keys.blank?

          keys.any? { |path| properties.key?(ComputeParameters.attribute_name(path)) }
        end

        def condition_parameters_exist_with_type?(property:, value:, properties:, **)
          keys = keys_from_parameters(property)

          return true if keys.blank?

          keys.any? { |path| properties.dig(ComputeParameters.attribute_name(path), 'type').in?(Array.wrap(value)) }
        end

        def condition_template_key?(value:, **)
          path = value.split('.')
          last = path.pop
          base = path.present? ? template.dig(*path) : template

          return false if base.nil?

          base.key?(last)
        end

        def condition_not_content_type?(**)
          !condition_content_type?(**)
        end

        def condition_content_type?(value:, **)
          content_types = Array.wrap(value)
          content_types.include?(template['content_type'])
        end

        def condition_feature_allowed?(value:, **)
          DataCycleCore.features.dig(value, 'enabled') &&
            (
              DataCycleCore.features.dig(value, 'allowed') ||
              template.dig('features', value, 'allowed')
            )
        end

        def generate_api_schema_types!
          @api_schema_types = Array.wrap(@template[:schema_ancestors])
            .map { |a| Array.wrap(a) }
            .reduce(&:zip)
            .flatten

          @api_schema_types << "dcls:#{@template[:name]}"
          @api_schema_types.concat(Array.wrap(@template.dig(:api, :type))) if @template.dig(:api, :type).present?
          @api_schema_types.compact!
          @api_schema_types.uniq!
        end
      end
    end
  end
end
