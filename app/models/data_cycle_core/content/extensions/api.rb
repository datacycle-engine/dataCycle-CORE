# frozen_string_literal: true

module DataCycleCore
  module Content
    module Extensions
      module Api
        def to_api_list
          {
            '@id' => id,
            '@type' => api_type,
            'dct:modified' => updated_at,
            'dct:created' => created_at,
            'dc:touched' => cache_valid_since
          }
        end

        def to_api_deleted_list
          {
            '@id' => thing_id,
            'dct:deleted' => deleted_at
          }
        end

        def to_api_default_values
          {
            '@id' => id,
            '@type' => api_type
          }
        end

        def legacy_api_type
          computed_types = api_schema_types&.reject { |t| t.start_with?('dcls:') }
          return computed_types.first if computed_types&.size == 1

          computed_types.presence || schema.dig('api', 'type') || try(:schema_type) || self.class.base_class.name.demodulize
        end

        def api_type
          api_types = api_schema_types.presence || [try(:schema_type) || self.class.base_class.name.demodulize, "dcls:#{template_name}"].flatten
          api_types.concat(Array.wrap(schema.dig('api', 'type'))).uniq! if schema.dig('api', 'type').present?
          api_types
        end

        def external_syncs_as_property_values
          external_connections_hash = []

          # #33550: the primary origin is now an is_primary import sync, so the loop below already
          # emits it (valueReference 'import') like any other sync - no separate column-based entry.
          # It led the list when it came from the columns, hence is_primary first; find_each would
          # order by the (random) uuid primary key instead and shuffle the payload between calls.
          # Unlike the other syncs it is emitted without a key as well, with a null value, as the
          # columns named the system a content comes from whether they held a key or not.
          external_system_syncs.includes(:external_system).order(is_primary: :desc, updated_at: :asc, id: :asc).each do |system_data|
            next if system_data.external_key.blank? && !system_data.is_primary?

            external_connections_hash << external_sync_property_value(
              property_id: system_data.external_system.identifier,
              value: system_data.external_key,
              value_reference: system_data.sync_type,
              url: system_data.external_detail_url
            )
          end

          external_connections_hash
        end

        private

        # url is only present for external systems with a configured external_detail_url
        def external_sync_property_value(property_id:, value:, value_reference:, url: nil)
          property_value = {
            '@type' => 'PropertyValue',
            'propertyID' => property_id,
            'value' => value,
            'valueReference' => value_reference
          }
          property_value['url'] = url if url.present?
          property_value
        end
      end
    end
  end
end
