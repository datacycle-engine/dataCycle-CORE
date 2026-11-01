# frozen_string_literal: true

json.collection do
  json.set! 'id', @watch_list.id
  json.set! 'name', @watch_list.name
  # item by item rather than json.array!(..., partial:, as:), see Api::V1::RoutingTest
  json.items do
    json.array! @watch_list.watch_list_data_hashes.order(created_at: :desc) do |item|
      json.partial! 'item', item:
    end
  end
end
