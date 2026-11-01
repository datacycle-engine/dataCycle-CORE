# frozen_string_literal: true

module DataCycleCore
  # An svg (like html or xml, Rails' content_types_to_serve_as_binary) runs its scripts as a page on
  # this host once it is opened at its own url, e.g. /assets/:id/logo.svg, and nginx hands the file
  # out through X-Accel-Redirect without the app's CSP. Embedded as an <img> it never runs them, so
  # the type stays and only the disposition turns into a download.
  module AssetFileSending
    private

    def send_asset_file(path, type:, filename:)
      disposition = ActiveStorage.content_types_to_serve_as_binary.include?(type) ? 'attachment' : 'inline'
      send_file path, type:, filename:, disposition:
    end
  end
end
