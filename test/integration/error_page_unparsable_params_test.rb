# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # ShowExceptions hands a failed request to ExceptionsController with its own query string and
  # body, so the error page must render even when those are what Rails cannot parse. Production
  # renders errors without details; the test environment would show its debug page instead.
  class ErrorPageUnparsableParamsTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    PRODUCTION_ERROR_RENDERING = {
      'action_dispatch.show_exceptions' => :all,
      'action_dispatch.show_detailed_exceptions' => false
    }.freeze

    setup do
      @env_config = Rails.application.env_config.slice(*PRODUCTION_ERROR_RENDERING.keys)
      Rails.application.env_config.merge!(PRODUCTION_ERROR_RENDERING)
    end

    teardown do
      Rails.application.env_config.merge!(@env_config)
    end

    test 'a missing route with a query string Rails cannot parse answers 404' do
      get '/nowhere?a=1&a[b]=2', headers: { 'Accept' => 'application/json' }

      assert_response :not_found
    end

    test 'a missing route with a form body Rails cannot parse answers 404' do
      post '/nowhere', params: 'a=1&a[b]=2', headers: { 'CONTENT_TYPE' => 'application/x-www-form-urlencoded', 'Accept' => 'application/json' }

      assert_response :not_found
    end

    test 'a missing route with a JSON body Rails cannot parse answers 404' do
      post '/nowhere', params: '{"a":', headers: { 'CONTENT_TYPE' => 'application/json', 'Accept' => 'application/json' }

      assert_response :not_found
    end

    test 'the html 404 page renders for a query string Rails cannot parse' do
      get '/nowhere?a=1&a[b]=2'

      assert_response :not_found
      assert_select '.exceptions-page.not_found'
    end
  end
end
