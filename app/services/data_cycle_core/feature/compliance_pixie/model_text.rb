# frozen_string_literal: true

module DataCycleCore
  module Feature
    class CompliancePixie < Base
      # The text a check sends to the model, built from a field's value.
      #
      # Rich text keeps its paragraphs apart: String#strip_tags would turn
      # <p>Erste Zeile.</p><p>Zweite</p> into "Erste Zeile.Zweite" and &amp; into a literal
      # "&amp;", so the model would quote text that is not in the field. Here every block boundary
      # becomes a blank line, <br> a line break, entities are decoded once, NBSP and CRLF become
      # a space and LF. The text comes from the field's ReviewFragment, i.e. after the field's own
      # sanitizing, so the model never quotes text the review cannot show. Placeholders and content
      # links keep their visible text; FindingPlacement still never marks it.
      class ModelText
        BLOCKS = ['p', 'div', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'li', 'ul', 'ol', 'dl', 'dt', 'dd', 'blockquote', 'pre',
                  'section', 'article', 'header', 'footer', 'aside', 'figure', 'figcaption', 'table', 'thead', 'tbody', 'tr'].freeze
        CELLS = ['td', 'th'].freeze

        class << self
          # @param source [String, nil] the field value
          # @param editor_kind [String] rich_text or plain_text
          # @param editor_size [String, nil] the rich text editor's sanitization mode
          # @return [String] model input, e.g. "Erste Zeile.\n\nZweite"
          def call(source, editor_kind, editor_size = nil)
            text = editor_kind == 'rich_text' ? from_html(source.to_s, editor_size) : source.to_s

            text.gsub("\r\n", "\n").tr("\r\u00A0", "\n ")
              .gsub(/[ \t]*\n[ \t]*/, "\n")
              .gsub(/\n{3,}/, "\n\n")
              .strip
          end

          private

          def from_html(html, editor_size)
            buffer = +''
            walk(ReviewFragment.build(html, 'rich_text', editor_size), buffer)
            buffer
          end

          def walk(node, buffer)
            node.children.each do |child|
              name = child.name
              next buffer << child.content if child.text?
              next buffer << "\n" if name == 'br'

              buffer << "\n\n" if BLOCKS.include?(name)
              walk(child, buffer)
              buffer << (CELLS.include?(name) ? ' ' : '')
              buffer << "\n\n" if BLOCKS.include?(name)
            end
          end
        end
      end
    end
  end
end
