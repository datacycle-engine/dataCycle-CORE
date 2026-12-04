# frozen_string_literal: true

module DataCycleCore
  module ApiBeforeActions
    extend ActiveSupport::Concern

    # The `(/:api_subversion)` prefix is removed on PATH_PREFIX_SUNSET_AT (#53792). A prefixed request
    # is told so by the Deprecation (RFC 9745) and Sunset (RFC 8594) response headers.
    PATH_PREFIX_DEPRECATED_AT = Time.utc(2026, 12, 1)
    PATH_PREFIX_SUNSET_AT = Time.utc(2027, 3, 1)

    included do
      before_action :set_api_version
      before_action :mark_path_prefix_deprecated, if: -> { request.path_parameters[:api_subversion].present? }
    end

    # The optional `(/:api_subversion)` route segment accepts any value and ignores it, because
    # external clients still request `/api/v4/endpoints/things/{id}` (#53792). Rails would copy the
    # request's segment into every URL the response builds: `api_v4_thing_url(id:)` would answer
    # with `/api/v4/endpoints/things/{id}` again. The nil default keeps the segment out of them.
    #
    # With the key present, Rails also skips the segment when it maps positional arguments, so
    # `api_v4_thing_url(content)` fills `:id`. A leading `nil` still works where a call passes every
    # segment, but shifts the rest where it leaves one out:
    # `classifications_api_v4_concept_scheme_url(nil, scheme, page: 2)` raises UrlGenerationError.
    #
    # @return [Hash] the controller's URL options with `api_subversion` cleared
    def url_options
      super.merge(api_subversion: nil)
    end

    private

    def set_api_version
      @api_context = controller_path.match(%r{.*/([a-z_]+)/v\d/.*})&.captures&.first
      @api_version = controller_path.match(%r{.*/v(\d+)/.*})&.captures&.first&.to_i
    end

    def mark_path_prefix_deprecated
      response.headers['Deprecation'] = "@#{PATH_PREFIX_DEPRECATED_AT.to_i}"
      response.headers['Sunset'] = PATH_PREFIX_SUNSET_AT.httpdate
    end

    # A param passed to a URL helper beats the url_options default, so a redirect that passes the
    # request's params on would answer `/api/v4/foo/universal/{id}` with
    # `Location: /api/v4/things/{id}?api_subversion=foo`.
    #
    # @param params [ActionController::Parameters] the request params a redirect passes on
    # @return [ActionController::Parameters] the same params without `api_subversion`
    def without_path_prefix(params)
      params.except(:api_subversion)
    end
  end
end
