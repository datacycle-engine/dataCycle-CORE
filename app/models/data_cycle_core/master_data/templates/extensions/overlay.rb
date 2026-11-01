# frozen_string_literal: true

module DataCycleCore
  module MasterData
    module Templates
      module Extensions
        module Overlay
          BASE_OVERLAY_POSTFIX = '_override'
          VIRTUAL_OVERLAY_POSTFIX = '_overlay'
          ADD_OVERLAY_POSTFIX = '_add'
          # NOTE: must NOT end in "_#{overlay_name}" (e.g. "_overlay") — such names are
          # treated as the virtual overlay view of a base property (see Content#attribute_to_h
          # and #method_missing), so "has_overlay" would resolve to a base "has" property.
          OVERLAY_PRESENT_PROPERTY_KEY = 'overlay_present'
          LEGACY_OVERLAY_RELATION_TYPES = ['embedded', 'linked'].freeze
          OVERLAY_POSTFIXES = {
            'embedded' => [BASE_OVERLAY_POSTFIX, ADD_OVERLAY_POSTFIX].freeze,
            'linked' => [BASE_OVERLAY_POSTFIX, ADD_OVERLAY_POSTFIX].freeze,
            'classification' => [ADD_OVERLAY_POSTFIX].freeze,
            'opening_time' => [BASE_OVERLAY_POSTFIX, ADD_OVERLAY_POSTFIX].freeze,
            'schedule' => [BASE_OVERLAY_POSTFIX, ADD_OVERLAY_POSTFIX].freeze
          }.freeze
          OVERLAY_PROP_EXCEPTIONS = [
            'overlay',
            'default_value',
            'compute',
            'virtual',
            'content_score',
            'exif',
            'validations',
            'api',
            'label',
            'position',
            'priority'
          ].freeze
          ALLOWED_PROP_OVERRIDES = ['default_value', 'ui'].freeze

          # A legacy overlay is an embedded template an original names in its overlay attribute
          # (features.overlay.allowed on the original); it may only carry the original's properties.
          #
          # @param templates [Array<Hash>] every template as TemplateImporter holds them
          # @param overlay_name [String] the template to find the originals of
          # @return [Array<Hash>] the originals whose overlay attribute names it
          def self.legacy_originals(templates, overlay_name)
            overlay_key = DataCycleCore::Feature::Overlay.attribute_keys.first
            return [] if overlay_key.blank?

            templates.select { |t| t.dig(:data, :features, :overlay, :allowed) && overlay_name == t.dig(:data, :properties, overlay_key, 'template_name') }
          end

          # @return [Array<String>] the names of every legacy overlay template
          def self.legacy_overlay_names(templates)
            overlay_key = DataCycleCore::Feature::Overlay.attribute_keys.first
            return [] if overlay_key.blank?

            templates.filter_map { |t| t.dig(:data, :properties, overlay_key, 'template_name') if t.dig(:data, :features, :overlay, :allowed) }
          end

          def overlay_version_prop(key, prop, version, allowed_visibilities = ['show', 'edit'])
            version_prop = prop.deep_dup.except(*OVERLAY_PROP_EXCEPTIONS)
            override_props = version_prop.dig('features', 'overlay', version)&.slice(*ALLOWED_PROP_OVERRIDES) || {}
            version_prop.deep_merge!(override_props)

            version_prop['features'] = {
              'overlay' => {
                'overlay_for' => key,
                'overlay_type' => version
              }
            }
            version_prop['local'] = true
            version_prop['visible'] = Visible.merge_visibility(version_prop['visible'], allowed_visibilities)
            version_prop['label'] = { key:, key_suffix: "overlay_#{version}" }

            if version_prop['storage_location'] == 'column'
              version_prop['storage_location'] = key == 'slug' ? 'translated_value' : 'value'
            end

            version_prop['ui']&.each_value do |v|
              v.delete('content_area') if v.is_a?(::Hash) && v['content_area'] == 'none'
            end

            remove_readonly_recursively!(version_prop)
            version_prop['ui'] ||= {}
            version_prop['ui']['edit'] ||= {}
            version_prop['ui']['edit']['data_attributes'] ||= {}
            version_prop['ui']['edit']['data_attributes']['overlay_type'] = version

            version_prop.deep_reject { |_k, v| DataHashService.blank?(v) }
          end

          def remove_readonly_recursively!(prop)
            return unless prop.is_a?(Hash)

            prop['ui']['edit'].delete('readonly') if prop.dig('ui', 'edit')&.key?('readonly')

            return unless prop['type'] == 'object' && prop['properties'].is_a?(Hash)

            prop['properties'].each_value do |sub_prop|
              remove_readonly_recursively!(sub_prop)
            end
          end

          def overlay_prop(key, prop, versions)
            overlay_prop = overlay_version_prop(key, prop, 'overlay', ['api'])
            overlay_prop['api'] = prop['api']&.deep_dup || {}
            overlay_prop['api']['name'] = key.camelize(:lower) if overlay_prop.dig('api', 'name').blank?
            overlay_prop['visible'] = ['api'] unless overlay_prop.key?('visible') || overlay_prop.dig('api', 'disabled') || overlay_prop.dig('api', 'v4', 'disabled')
            overlay_prop['virtual'] = {
              'module' => 'Common',
              'method' => 'overlay',
              'parameters' => [key, *versions]
            }

            overlay_prop.deep_reject { |_k, v| DataHashService.blank?(v) }
          end

          def add_overlay_properties!(properties)
            overlay_props = properties.filter { |_k, prop| prop&.[](:overlay) }
            overlay_attribute_keys = legacy_overlay_attribute_keys(properties)

            if overlay_props.present?
              all_props = properties.to_a

              overlay_props.each do |key, prop|
                new_index = all_props.pluck(0).index(key) + 1
                transform_prop_with_overlay!(prop)
                versions = Overlay.allowed_postfixes_for_type(prop['type'])
                versions.map! { |v| key + v }
                overlay_attribute_keys.concat(versions)
                new_versions = versions.map do |version|
                  [version, overlay_version_prop(key, prop, version.delete_prefix("#{key}_"))]
                end

                new_versions.push([key + VIRTUAL_OVERLAY_POSTFIX, overlay_prop(key, prop, versions)])
                all_props.insert(new_index, *new_versions)
              end

              properties.clear.merge!(all_props.to_h)
            end

            add_overlay_present_property!(properties, overlay_attribute_keys)

            properties
          end

          # Legacy (embedded/linked) overlays: the overlay relation attribute (configured
          # via features.overlay.attribute_keys, e.g. "overlay") holds a child content with
          # the override values. Including it as a compute parameter makes overlay_present
          # true for contents carrying a populated legacy overlay too — and injects the flag
          # on templates that have only a legacy overlay (no inline *_override/*_add).
          def legacy_overlay_attribute_keys(properties)
            Array.wrap(DataCycleCore.features&.dig('overlay', 'attribute_keys')).select do |key|
              LEGACY_OVERLAY_RELATION_TYPES.include?(properties.dig(key, 'type'))
            end
          end

          # denormalized, advanced-searchable flag: true when any inline-overlay
          # attribute (*_override / *_add) OR the legacy overlay relation holds a present
          # value. The override/add and legacy overlay attribute names are baked in as
          # static compute.parameters at template generation time so the dependency tracker
          # recomputes it on partial updates, and recompute_on_classification_change covers
          # classification overlays.
          # It takes no default_value: the compute stores false wherever it runs, a create included,
          # and where it does not, as in a locale added without an overlay value, the "without
          # overlay" filter (Filter::Common::Overlay) reads the blank flag as false.
          def add_overlay_present_property!(properties, overlay_attribute_keys)
            return properties if overlay_attribute_keys.blank?

            properties[OVERLAY_PRESENT_PROPERTY_KEY] = {
              'label' => OVERLAY_PRESENT_PROPERTY_KEY,
              'type' => 'boolean',
              'storage_location' => 'translated_value',
              'advanced_search' => true,
              'compute' => {
                'module' => 'Overlay',
                'method' => 'overlay_present',
                'fallback' => false,
                'recompute_on_classification_change' => true,
                'parameters' => overlay_attribute_keys
              },
              'visible' => false,
              'api' => { 'disabled' => true }
            }

            properties
          end

          def transform_prop_with_overlay!(prop)
            prop.delete('overlay')
            prop['features'] ||= {}
            prop['features'].deep_merge!({ 'overlay' => { allowed: true } })
          end

          def self.allowed_postfixes_for_type(type)
            Array.wrap(OVERLAY_POSTFIXES[type].dup || [BASE_OVERLAY_POSTFIX])
          end

          def self.disable_original_property!(prop)
            prop['api'] ||= {}
            prop['api']['disabled'] = true
            prop['api']['v4']['disabled'] = true if prop.dig('api', 'v4')&.key?('disabled')
          end

          def self.disable_original_properties!(properties)
            properties.each_value do |prop|
              disable_original_property!(prop) if prop&.dig('features', 'overlay', 'allowed')
            end
          end
        end
      end
    end
  end
end
