# frozen_string_literal: true

module DataCycleCore
  # Answers a multipart body Rack cannot parse with 400 and Rack's reason instead of a bare 500.
  #
  # Rack::MethodOverride parses every form POST before ShowExceptions is reached and rescues Rack's
  # query parser errors there but not the multipart ones, so those escaped to Puma. Parsing here
  # covers every request method, and Rack keeps the result for MethodOverride and Rails' params.
  #
  # Rack 3.2.9 parses the Content-Type by RFC 9110 and would reject an unquoted
  # `boundary=----=_Part_0` with Rack::Multipart::BoundaryTooLongError, which 3.2.8 still accepted.
  class RejectMalformedMultipartMiddleware
    def initialize(app)
      @app = app
    end

    # @param env [Hash] the Rack environment
    # @return [Array] the app's response, or a 400 naming why Rack rejected the multipart body
    def call(env)
      request = Rack::Request.new(env)
      request.POST if request.media_type&.start_with?('multipart/')
    rescue Rack::BadRequest, EOFError => e
      reject(request, e)
    else
      @app.call(env)
    end

    private

    # Nothing else records the request: it never reaches the Rails request log or the error tracker.
    def reject(request, error)
      Rails.logger.warn("Rejected #{request.request_method} #{request.path} with Content-Type #{request.content_type.to_s.truncate(200).inspect} and User-Agent #{request.user_agent.to_s.truncate(200).inspect}: #{error.message}")

      [400, { 'content-type' => 'text/plain; charset=utf-8' }, ["Bad Request: #{error.message}"]]
    end
  end
end
