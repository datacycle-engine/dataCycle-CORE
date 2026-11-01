# frozen_string_literal: true

default_options = {
  hidden_attributes: DataCycleCore.special_data_attributes + ['external_source_id', 'external_key']
}

options = default_options.merge(defined?(options) ? options || {} : {})

(content.asset_property_names - options[:hidden_attributes]).each do |property|
  data = content.send(property)

  next if data.blank?

  # asset by asset rather than json.array!(..., partial:, as:), see Api::V1::RoutingTest
  json.set! property.pluralize.camelize(:lower) do
    json.array! Array(data) do |asset|
      json.partial! 'asset', asset:
    end
  end
end
