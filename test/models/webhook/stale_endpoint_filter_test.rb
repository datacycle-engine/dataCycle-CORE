# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Webhook
    # An export endpoint is a stored filter, and one naming a filter that no longer exists raises
    # Error::Filter::UnknownFilterMethodError when the webhook asks it whether it holds the content
    # (#53706). Webhook::Base.execute_all reports that and goes on, as the save has committed already.
    class StaleEndpointFilterTest < DataCycleCore::TestCases::ActiveSupportTestCase
      before(:all) do
        admin = DataCycleCore::User.find_by(email: 'admin@datacycle.at')
        endpoint = DataCycleCore::StoredFilter.create!(name: 'Stale Export Endpoint', user_id: admin.id, parameters: [{ 't' => 'template_names', 'v' => ['Artikel'] }])
        endpoint.update_column(:parameters, [{ 't' => 'with_external_source_names', 'v' => ['x'] }])

        @external_system = DataCycleCore::ExternalSystem.create!(
          name: 'Stale Endpoint ES',
          config: { 'export_config' => { 'update' => { 'filter' => { 'endpoints' => [endpoint.id] } } } }
        )
        @content = create_content('Artikel', { name: 'Stale Endpoint Article' })
      end

      test 'a save whose export endpoint names no filter method is saved and the failure reported' do
        failures = []
        report = ->(*, payload) { failures << payload[:exception] }

        saved = ActiveSupport::Notifications.subscribed(report, 'webhooks_failed.datacycle') do
          DataCycleCore.stub(:webhooks, [@external_system.name]) do
            @content.set_data_hash(data_hash: { name: 'Stale Endpoint Article, renamed' })
          end
        end

        assert saved
        assert_equal 'Stale Endpoint Article, renamed', @content.reload.name
        assert_equal [DataCycleCore::Error::Filter::UnknownFilterMethodError], failures.map(&:class)
      end
    end
  end
end
