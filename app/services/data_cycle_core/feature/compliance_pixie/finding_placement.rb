# frozen_string_literal: true

module DataCycleCore
  module Feature
    class CompliancePixie < Base
      # Locates validated findings in a field's original value and marks each located quote, so the
      # review modal can replace or restore it without searching for the quote a second time.
      #
      # A quote is located only as a whole occurrence inside one text node of the field: whitespace
      # runs and non-breaking spaces count as one space, the original characters are kept. The
      # first finding quoting "nachhaltig" takes the first free occurrence, the second the next one.
      # Anything else stays visible in the finding list but cannot be selected:
      #
      #   not_found  the quote is nowhere in the text
      #   cross_node it spans a formatting boundary, e.g. nach<strong>haltig</strong>
      #   overlap    every occurrence is already taken by, or overlaps, an earlier finding
      #   protected  it only occurs inside a placeholder or content link
      #
      # Placement runs on the DOM of the field's ReviewFragment, never on serialized HTML.
      class FindingPlacement
        MARKER_CLASS = ReviewFragment::MARKER_CLASS
        WHITESPACE = /[[:space:]\u00A0]+/
        # soft hyphen and zero-width characters: invisible, so a model copying the text drops them
        INVISIBLE = /[\u00AD\u200B-\u200D\u2060\uFEFF]/

        # @param source [String, nil] the field value the quotes are located in
        # @param editor_kind [String] rich_text, or plain_text whose value is literal text
        # @param editor_size [String, nil] the rich text editor's sanitization mode, e.g. full
        def initialize(source:, editor_kind:, editor_size: nil)
          @source = source.to_s
          @rich = editor_kind == 'rich_text'
          @mode = editor_size
        end

        # Selectable means the review can swap the marker for the suggestion, also in a read-only
        # field, whose final text is then copied rather than applied.
        #
        # @param findings [Array<Hash>] validated findings in model order, quote under 'quote'
        # @return [Hash] original_html (the sanitized rich value, or the plain string unchanged),
        #   marked_html and the findings, each with id f1, f2, … and placement, manual_reason and
        #   selectable; a finding without a suggestion string is marked but never selectable
        def place(findings)
          fragment = ReviewFragment.build(@source, @rich ? 'rich_text' : 'plain_text', @mode)
          original_html = @rich ? ReviewFragment.serialize(fragment) : @source
          nodes = text_nodes(fragment)
          reserved = {}

          placed = findings.each_with_index.map do |finding, index|
            id = "f#{index + 1}"
            location, reason = locate(normalize(finding['quote']).strip, nodes, reserved)
            (reserved[location[0]] ||= []) << [location[1], location[2], id] if location

            finding.merge(
              'id' => id,
              'placement' => location ? 'marked' : 'manual_only',
              'manual_reason' => reason,
              'selectable' => location.present? && finding['suggestion'].is_a?(::String)
            )
          end

          reserved.each { |node, ranges| mark(node, ranges) }

          { original_html:, marked_html: ReviewFragment.serialize(fragment), findings: placed }
        end

        private

        TextNode = Struct.new(:node, :normalized, :offsets, :protected)

        def text_nodes(fragment)
          fragment.xpath('.//text()').map do |node|
            normalized, offsets = normalize_with_offsets(node.content)
            TextNode.new(node, normalized, offsets, ReviewFragment.protected?(node))
          end
        end

        # Collapses whitespace and drops invisible characters like #normalize, recording for every
        # normalized character the index of the original character it stands for (a collapsed
        # run maps to its first one).
        def normalize_with_offsets(text)
          normalized = +''
          offsets = []

          text.to_s.each_char.with_index do |char, index|
            next if char.match?(INVISIBLE)

            if char.match?(WHITESPACE)
              next if normalized.end_with?(' ')

              char = ' '
            end

            normalized << char
            offsets << index
          end
          offsets << text.to_s.length

          [normalized, offsets]
        end

        def normalize(text)
          text.to_s.gsub("\r\n", "\n").gsub(INVISIBLE, '').gsub(WHITESPACE, ' ')
        end

        # @return [Array] [[text node, start, end] or nil, manual reason or nil]
        def locate(quote, nodes, reserved)
          return [nil, 'not_found'] if quote.empty?

          eligible, protected_nodes = nodes.partition { |text_node| !text_node.protected }
          overlapped = false
          eligible.each do |text_node|
            each_occurrence(text_node.normalized, quote) do |from, to|
              start = text_node.offsets[from]
              finish = text_node.offsets[to]
              taken = reserved.fetch(text_node.node, []).any? { |other_start, other_end, _| (start...finish).overlap?(other_start...other_end) }
              next overlapped = true if taken

              return [[text_node.node, start, finish], nil]
            end
          end

          return [nil, 'overlap'] if overlapped
          return [nil, 'protected'] if protected_nodes.any? { |text_node| text_node.normalized.include?(quote) }
          return [nil, 'cross_node'] if spans_nodes?(eligible, quote)

          [nil, 'not_found']
        end

        def each_occurrence(haystack, needle)
          from = haystack.index(needle)
          while from
            yield from, from + needle.length
            from = haystack.index(needle, from + 1)
          end
        end

        # Adjacent inline nodes join without a space (nach<strong>haltig</strong>), block
        # boundaries with one; either reading counts, since neither can be marked.
        def spans_nodes?(nodes, quote)
          texts = nodes.map(&:normalized)

          [texts.join, texts.join(' ')].any? { |text| normalize(text).include?(quote) }
        end

        # Splits a text node into its original text and one marker element per located finding.
        def mark(node, ranges)
          text = node.content
          document = node.document
          position = 0

          ranges.sort_by(&:first).each do |start, finish, id|
            node.add_previous_sibling(Nokogiri::XML::Text.new(text[position...start], document)) if start > position
            marker = document.create_element('span', class: MARKER_CLASS, 'data-finding' => id)
            marker.add_child(Nokogiri::XML::Text.new(text[start...finish], document))
            node.add_previous_sibling(marker)
            position = finish
          end

          node.add_previous_sibling(Nokogiri::XML::Text.new(text[position..], document)) if position < text.length
          node.remove
        end
      end
    end
  end
end
