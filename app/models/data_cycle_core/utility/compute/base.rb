# frozen_string_literal: true

module DataCycleCore
  module Utility
    module Compute
      module Base
        # [#51679] One pass computing its keys into one data hash: the inline pass of
        # Extensions::ComputedValue#check_update_computed, the compute.after_save recompute, an
        # UpdateAsyncComputedPropertiesJob, a recompute through
        # Extensions::ComputedValue#update_computed_values_for_locale. See #load_missing_values.
        Pass = Data.define(:computed_keys, :data_hash, :force) do
          # @param key [String] a property the reading compute has no value for
          # @param content [DataCycleCore::Thing] the content the pass computes
          # @return [Boolean] whether the pass recomputes the property or one of the inputs it reads
          def recomputes?(key, content)
            computed_keys.include?(key) || content.flat_computed_parameters(key).intersect?(computed_keys)
          end
        end
        private_constant :Pass

        class << self
          # @param force [Boolean] whether to compute key although none of its inputs is part of
          #   data_hash - every pass but the inline one of an update does
          # @param computed_keys [Array<String>] all keys of the pass computing key into data_hash
          def compute_values(key, data_hash, content, current_user = nil, force = false, computed_keys = [key])
            return if data_hash.key?(key)

            properties = content.properties_for(key)&.with_indifferent_access

            return unless properties&.key?('compute')
            return unless conditions_satisfied?(content, properties, current_user)

            computed_parameters = parameter_keys(content, properties)
            computed_value_hash = data_hash.dc_deep_dup

            return if skip_compute_value?(key, computed_value_hash, content, computed_parameters, Pass.new(computed_keys:, data_hash:, force:), current_user)

            method_name = DataCycleCore::ModuleService
              .load_module(properties.dig('compute', 'module').classify, 'Utility::Compute')
              .method(properties.dig('compute', 'method'))

            data_hash[key] = method_name.call(
              computed_parameters: computed_parameters.index_with { |v| computed_value_hash[v] },
              key:,
              data_hash: computed_value_hash,
              content:,
              computed_definition: properties,
              current_user:
            )

            # keep fallback for imported computed values
            data_hash[key] = content.attribute_to_h(key) if DataCycleCore::DataHashService.blank?(data_hash[key]) && properties.dig('compute', 'fallback').to_s != 'false'
          end

          # The attributes a compute is handed. The import already prunes the list to the template's
          # attributes (MasterData::Templates::ComputeParameters), but a template imported before that
          # keeps naming the ones it lacks until its project reimports, and Content#attribute_to_h
          # raises for those.
          #
          # @return [Array<String>] attribute names
          def parameter_keys(content, properties)
            DataCycleCore::MasterData::Templates::ComputeParameters.attribute_names(properties).intersection(content.property_names)
          end

          def conditions_satisfied?(content, properties, current_user)
            return true unless properties['compute'].key?('condition')

            Array.wrap(properties.dig('compute', 'condition')).compact_blank.each do |condition|
              return false unless condition_satisfied?(content, condition, current_user)
            end

            true
          end

          def condition_satisfied?(content, definition, current_user)
            expected_value = definition['value']

            value = case definition['type']
                    when 'external_source'
                      content&.external_source&.default_options&.dig(definition['name'])
                    when 'I18n'
                      I18n.send(definition['name'])
                    when 'content'
                      definition['name']&.split('.')&.inject(content, &:try)
                    when 'current_user'
                      allowed_methods = ['present?', 'nil?']
                      raise 'unknown method for current_user' unless allowed_methods.include?(definition['name'])

                      current_user.try(definition['name'])
                    else
                      raise 'Unknown type for validation'
                    end

            send(definition['method'], value, expected_value)
          end

          # [#51679] A parameter the running pass recomputes - one of its keys, or one reading such a
          # key - is computed now, into the pass's own data hash. The pass runs in the JSONB key order
          # of the template, shorter keys first, so copyright_notice reads copyright_notice_computed
          # before the pass reached it; from the pass's data hash the pass then takes it rather than
          # computing it a second time.
          #
          # Everything else is read from the record, because this save does not change it: the inline
          # pass of an update selects what depends on its diff, a create selects every key, and the
          # compute.after_save pass and the UpdateAsyncComputedPropertiesJob find the inline values
          # stored. That includes a key the pass declines to compute: a :condition: forbidding it,
          # which lets contributor_generated drop the agent of a description_generated an editorial
          # description replaced, or none of its inputs in the data of a save adding a locale.
          #
          # @param missing_keys [Array<String>] parameters of a compute that carry no value yet
          # @param computed_value_hash [Hash] the reading compute's copy of the pass's data hash
          # @param pass [Pass] the pass the reading compute runs in
          def load_missing_values(missing_keys, content, computed_value_hash, current_user, pass)
            missing_keys.each do |missing_key|
              compute_values(missing_key, pass.data_hash, content, current_user, pass.force, pass.computed_keys) if pass.recomputes?(missing_key, content)
              computed_value_hash[missing_key] = pass.data_hash.fetch(missing_key) { content.attribute_to_h(missing_key) }
            end
          end

          # A pass that does not force it - the inline pass of an update - skips a compute none of
          # whose inputs is part of its data hash.
          #
          # @return [Boolean] whether the compute is skipped
          def skip_compute_value?(key, computed_value_hash, content, computed_parameters, pass, current_user)
            missing_keys = computed_parameters.difference(computed_value_hash.keys)

            return false if missing_keys.empty?
            return true if !pass.force && !computed_value_hash.keys.intersect?(content.flat_computed_parameters(key, computed_value_hash, true))

            load_missing_values(missing_keys, content, computed_value_hash, current_user, pass)

            false
          end

          def equals?(value_a, value_b)
            value_a == value_b
          end

          def exists?(value_a, _value_b)
            value_a.present?
          end

          # Named not_exists? rather than blank?: #condition_satisfied? dispatches the configured
          # :method: with send on this module, so a two-argument blank? would override
          # ActiveSupport's Object#blank? for Utility::Compute::Base itself.
          def not_exists?(value_a, _value_b)
            value_a.blank?
          end
        end
      end
    end
  end
end
