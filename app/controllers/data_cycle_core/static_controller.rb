# frozen_string_literal: true

module DataCycleCore
  class StaticController < ApplicationController
    AUTHORIZED_FOLDERS = ['docs', 'guides', 'static'].freeze

    def show
      @root_path = params[:root_path] || 'docs'
      raise ActiveRecord::RecordNotFound unless AUTHORIZED_FOLDERS.include?(@root_path)

      @markdown = render_markdown
    end

    private

    def render_markdown
      full_paths = DataCycleCore.root_paths.map { |p| p.join(@root_path, "#{sanitized_path}.{md,md.erb}") }
      markdown_path = Dir.glob(full_paths).first
      raise ActiveRecord::RecordNotFound if markdown_path.nil?

      DataCycleCore::Static::Markdown.to_html(payload_for(markdown_path))
    end

    # The .md.erb extension is what declares a page a template; a plain .md is served literally.
    # Every page used to be ERB-evaluated, so a doc that merely mentioned `<%` in prose would
    # raise ActionView::SyntaxErrorInTemplate rather than render it.
    def payload_for(markdown_path)
      payload = File.read(markdown_path)

      markdown_path.end_with?('.erb') ? render_to_string(inline: payload) : payload
    end

    def sanitized_path
      return 'overview' if params['path'].blank?

      decoded = CGI.unescape(params['path'])
      raise ActiveRecord::RecordNotFound if decoded.include?('..') || !%r{\A[a-zA-Z0-9_\-/]+\z}.match?(decoded)

      decoded
    end
  end
end
