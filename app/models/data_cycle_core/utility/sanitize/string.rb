# frozen_string_literal: true

module DataCycleCore
  module Utility
    module Sanitize
      module String
        class << self
          def format_html(string)
            disable_formatting = Nokogiri::XML::Node::SaveOptions::DEFAULT_HTML ^ Nokogiri::XML::Node::SaveOptions::FORMAT
            Loofah.fragment(string).to_html(save_with: disable_formatting)
          end

          # A text that may carry HTML, as a reader that is not a browser takes it -- an MCP client, a
          # language model, an editor offered a pixie's suggestion: its markup is only noise there.
          # Not String#strip_tags, which runs "<p>a</p><p>b</p>" together as "ab" and leaves "&amp;"
          # standing; entities come back decoded, so a caller pasting the text as HTML escapes it.
          #
          # @param html [String, nil]
          # @param squish [Boolean] false keeps the blank lines between blocks, for a reader that
          #   tells paragraphs apart
          # @return [String, nil] nil when no text remains
          def plain_text(html, squish: true)
            text = Loofah.html5_fragment(html.to_s).to_text(encode_special_chars: false)

            (squish ? text.squish : text.strip).presence
          end
        end
      end
    end
  end
end
