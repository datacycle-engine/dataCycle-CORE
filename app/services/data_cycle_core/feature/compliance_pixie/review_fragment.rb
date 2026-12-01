# frozen_string_literal: true

module DataCycleCore
  module Feature
    class CompliancePixie < Base
      # The one parsed form of a field value that both the model text (ModelText) and the finding
      # markers (FindingPlacement) are built from, so a quote the model copies is searched in the
      # same text: a rich value sanitized with the field's own allowlist, a plain value as one
      # text node.
      #
      # Placeholders and content links are wrapped in a temporary dc-compliance-protected element
      # before sanitizing, because a mode that unwraps <span class="dc--placeholder"> would
      # otherwise merge its text into the neighbouring text node. Lookalike markers lose their
      # marker class and data-finding, never their element. .serialize drops the wrappers again.
      class ReviewFragment
        MARKER_CLASS = 'dc-compliance-finding'
        PROTECTED = '.dc--placeholder, .dc--contentlink, [data-dc-placeholder], contentlink'
        PROTECTED_WRAPPER = 'dc-compliance-protected'
        REMOVED = './/script | .//style | .//form | .//template | .//noscript | .//comment()'

        # The field's allowlist plus the temporary protected wrapper.
        class Scrubber < Rails::HTML::PermitScrubber
          private

          def keep_node?(node)
            node.name == PROTECTED_WRAPPER || super
          end
        end

        class << self
          # @param source [String] the field value
          # @param editor_kind [String] rich_text, or plain_text whose value is literal text
          # @param editor_size [String, nil] the rich text editor's sanitization mode, e.g. full
          # @return [Loofah::HTML5::DocumentFragment]
          # @raise [RequestError] invalid_request for markup nested deeper than the parser allows
          def build(source, editor_kind, editor_size = nil)
            fragment = Loofah.html5_fragment('')
            return fragment.tap { |root| root.add_child(Nokogiri::XML::Text.new(source, root.document)) } unless editor_kind == 'rich_text'

            fragment = Loofah.html5_fragment(source)
            fragment.xpath(REMOVED).each(&:remove)
            fragment.css(PROTECTED).each { |element| element.wrap("<#{PROTECTED_WRAPPER}></#{PROTECTED_WRAPPER}>") }
            neutralize_markers(fragment)
            fragment.scrub!(scrubber(editor_size))
          rescue ArgumentError # Nokogiri's tree depth limit
            raise RequestError, 'invalid_request'
          end

          # @param fragment [Loofah::HTML5::DocumentFragment] a built fragment, markers included
          # @return [String] its HTML without the protected wrappers
          def serialize(fragment)
            copy = fragment.dup
            copy.css(PROTECTED_WRAPPER).each { |wrapper| unwrap(wrapper) }
            copy.to_html
          end

          # A reviewed rich value for writing back: the review modal builds it from marked_html, and
          # none of that may be stored. Marker spans give back their text, any other element keeps
          # itself without the marker attributes, and script/style content is dropped: the save's
          # sanitizer would unwrap <script> and keep alert(1) as text.
          #
          # @param html [String]
          # @return [String]
          def strip_markers(html)
            fragment = Loofah.html5_fragment(html)
            fragment.xpath(REMOVED).each(&:remove)
            fragment.css("span.#{MARKER_CLASS}").each { |marker| unwrap(marker) }
            neutralize_markers(fragment)
            fragment.to_html
          end

          # @param node [Nokogiri::XML::Node]
          # @return [Boolean] whether the node sits in a placeholder or content link
          def protected?(node)
            node.ancestors.any? { |ancestor| ancestor.name == PROTECTED_WRAPPER }
          end

          private

          def neutralize_markers(fragment)
            fragment.css(".#{MARKER_CLASS}, [data-finding]").each do |element|
              element.remove_attribute('data-finding')
              element.remove_class(MARKER_CLASS)
              element.remove_attribute('class') if element['class'].to_s.strip.empty?
            end
          end

          def unwrap(element)
            element.children.each { |child| element.add_previous_sibling(child) }
            element.remove
          end

          def scrubber(editor_size)
            allowlist = DataCycleCore::MasterData::DataConverter.sanitization_allowlist(editor_size)

            Scrubber.new.tap do |scrubber|
              scrubber.tags = allowlist[:tags]
              scrubber.attributes = allowlist[:attributes]
            end
          end
        end
      end
    end
  end
end
