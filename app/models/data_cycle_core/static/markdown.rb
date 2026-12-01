# frozen_string_literal: true

module DataCycleCore
  module Static
    # Redcarpet configuration shared by every markdown page dataCycle serves - /docs, /guides,
    # /static and /release_notes.
    module Markdown
      HTML_OPTIONS = {
        with_toc_data: true,
        hard_wrap: true
      }.freeze

      MARKDOWN_OPTIONS = {
        no_intra_emphasis: true,
        fenced_code_blocks: true,
        lax_spacing: true,
        autolink: true,
        tables: true
      }.freeze

      # escape_html renders raw tags in the source as text. /docs is hand-written and uses a few
      # inline tags (`<i class="fa ...">`), so it stays off there; release notes are machine-written
      # and pushed without review, so they turn it on.
      def self.to_html(payload, escape_html: false)
        Redcarpet::Markdown.new(
          DataCycleCore::Static::MarkdownHtmlRenderer.new(**HTML_OPTIONS, escape_html:),
          **MARKDOWN_OPTIONS
        ).render(payload)
      end
    end
  end
end
