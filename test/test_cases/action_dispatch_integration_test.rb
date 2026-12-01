# frozen_string_literal: true

require 'helpers/minitest_hook_helper'
require 'helpers/active_storage_helper'
require 'helpers/search_results_helper'
require 'minitest/mock'

module DataCycleCore
  module TestCases
    class ActionDispatchIntegrationTest < ActionDispatch::IntegrationTest
      include ActiveJob::TestHelper
      include Devise::Test::IntegrationHelpers
      include Engine.routes.url_helpers
      include DataCycleCore::MinitestHookHelper
      include DataCycleCore::ActiveStorageHelper
      include DataCycleCore::SearchResultsHelper

      attr_reader :current_user

      delegate :create_watch_list, to: 'DataCycleCore::TestPreparations'

      before(:all) do
        @routes = Engine.routes
      end

      private

      def create_content(template_name, data = {}, user = nil, prevent_history: false)
        content = DataCycleCore::TestPreparations
          .create_content(template_name:, data_hash: data, user:, prevent_history:)
        perform_enqueued_jobs
        content
      end

      def auth_headers(user)
        { Authorization: "Bearer #{user.access_token}" }
      end

      def with_diff_raising_for(key, &)
        differ_new = DataCycleCore::MasterData::Differs::Object.method(:new)
        raising_for_key = lambda do |a, b, template, *args|
          raise "#{key} differ failed" if template.key?(key)

          differ_new.call(a, b, template, *args)
        end

        DataCycleCore::MasterData::Differs::Object.stub(:new, raising_for_key, &)
      end
    end
  end
end
