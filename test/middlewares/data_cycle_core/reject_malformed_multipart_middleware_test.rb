# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class RejectMalformedMultipartMiddlewareTest < DataCycleCore::TestCases::ActiveSupportTestCase
    BOUNDARY = 'AaB03x'

    def multipart_env(method:, boundary:)
      body = "--#{boundary}\r\nContent-Disposition: form-data; name=\"name\"\r\n\r\nvalue\r\n--#{boundary}--\r\n"

      Rack::MockRequest.env_for('/upload', method:, 'CONTENT_TYPE' => "multipart/form-data; boundary=#{boundary}", input: body)
    end

    test 'answers a multipart body Rack rejects with 400 and its reason, whatever the request method' do
      app_called = false
      middleware = DataCycleCore::RejectMalformedMultipartMiddleware.new(lambda { |_env|
        app_called = true
        [200, {}, ['ok']]
      })

      status, headers, body = middleware.call(multipart_env(method: 'PATCH', boundary: 'a' * 71))

      assert_equal 400, status
      assert_equal 'text/plain; charset=utf-8', headers['content-type']
      assert_equal ['Bad Request: multipart boundary size too large (71 characters)'], body
      assert_not app_called
    end

    test 'logs the method, path, Content-Type, User-Agent and reason of a rejected request' do
      logged = []
      middleware = DataCycleCore::RejectMalformedMultipartMiddleware.new(->(_env) { [200, {}, ['ok']] })
      env = multipart_env(method: 'PATCH', boundary: 'a' * 71).merge('HTTP_USER_AGENT' => 'ERP/1.0')

      Rails.logger.stub(:warn, ->(message = nil, &) { logged << message.to_s }) { middleware.call(env) }

      assert_equal ["Rejected PATCH /upload with Content-Type \"multipart/form-data; boundary=#{'a' * 71}\" and User-Agent \"ERP/1.0\": multipart boundary size too large (71 characters)"], logged
    end

    test 'passes a parseable multipart request on with its body already parsed' do
      received = nil
      middleware = DataCycleCore::RejectMalformedMultipartMiddleware.new(lambda { |env|
        received = env
        [200, {}, ['ok']]
      })

      status, = middleware.call(multipart_env(method: 'POST', boundary: BOUNDARY))

      assert_equal 200, status
      assert_equal({ 'name' => 'value' }, received['rack.request.form_hash'])
    end
  end
end
