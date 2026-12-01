# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class Utf8CleanerMiddlewareTest < DataCycleCore::TestCases::ActiveSupportTestCase
    test 'passes the sanitized env through to the app' do
      status, received = call_middleware(Rack::MockRequest.env_for('/'))

      assert_equal 200, status
      assert received
    end

    test 'a query string sent unencoded reaches the app percent-encoded' do
      status, received = call_middleware(env_with_query_string('q=Straße&a[b]=ä'.b))

      assert_equal 200, status
      assert_equal 'q=Stra%C3%9Fe&a%5Bb%5D=%C3%A4', received['QUERY_STRING']
    end

    test 'a Latin-1 byte in a query string sent unencoded reaches the app as UTF-8' do
      _status, received = call_middleware(env_with_query_string("q=Stra\xDFe".b))

      assert_equal 'q=Stra%C3%9Fe', received['QUERY_STRING']
    end

    test 'returns a 400 response when the app raises an encoding error' do
      middleware = DataCycleCore::Utf8CleanerMiddleware.new(->(_env) { raise Encoding::UndefinedConversionError })

      assert_equal [400, {}, ['Bad Request']], middleware.call(Rack::MockRequest.env_for('/'))
    end

    private

    def call_middleware(env)
      received = nil
      middleware = DataCycleCore::Utf8CleanerMiddleware.new(lambda { |app_env|
        received = app_env
        [200, {}, ['ok']]
      })

      status, = middleware.call(env)
      [status, received]
    end

    # Rack::MockRequest.env_for parses its URI, which rejects the raw bytes Puma passes through.
    def env_with_query_string(query_string)
      Rack::MockRequest.env_for('/').merge('QUERY_STRING' => query_string)
    end
  end
end
