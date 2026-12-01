# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Rack::MethodOverride parses a form POST before ShowExceptions: RejectMalformedMultipartMiddleware
  # has to sit in front of it, or a body Rack rejects escapes the app as an exception.
  class MalformedMultipartTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    test 'a multipart POST Rack cannot parse is answered with 400 and the reason' do
      boundary = 'a' * 71

      post '/', params: "--#{boundary}\r\n\r\n--#{boundary}--\r\n", headers: { 'CONTENT_TYPE' => "multipart/form-data; boundary=#{boundary}" }

      assert_response :bad_request
      assert_equal 'Bad Request: multipart boundary size too large (71 characters)', response.body
    end
  end
end
