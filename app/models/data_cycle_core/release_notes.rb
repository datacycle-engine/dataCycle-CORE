# frozen_string_literal: true

module DataCycleCore
  # The customer-facing release notes of one module: a RELEASE_NOTES.md at the root of the host
  # project or of a vendored dataCycle engine, beside that repository's technical CHANGELOG.md.
  #
  # A module is listed exactly when it ships the file, and the file describes itself - its `# `
  # line names the module, its first `## ` line starts with the newest released version. Nothing is
  # registered anywhere, so a new submodule appears here as soon as its first release is pulled in.
  #
  # The release-notes generator in datacycle/utilities/datacycle-release-notes writes those two
  # lines, and its prompt.md asks the model for the markup #tag_labels sets apart.
  # test/models/release_notes_test.rb and the generator's own test pin the same file.
  class ReleaseNotes
    FILE_NAME = 'RELEASE_NOTES.md'
    # Rails.root is /app inside the container, so its basename names no module.
    PROJECT_SLUG = 'project'

    # One `## ` section: its heading, `26.07.03 - 2026-07-07`, and the rendered markdown below it.
    Release = Data.define(:heading, :html) do
      # @return [String] `26.07.03`, the heading's first word
      def version
        heading.split.first
      end

      # @return [Date, nil] the date after the version, nil for a heading that carries none
      def date
        Date.iso8601(heading.split(' - ', 2).last)
      rescue Date::Error
        nil
      end
    end

    # ` (KI): ` after an entry's bold type, as prompt.md asks for
    ENTRY_CATEGORY = /\A\s*\(([^()]+)\):\s*/
    # The types prompt.md gives an entry, each with the badge colour it is shown in.
    ENTRY_TYPES = { 'Neu' => 'new', 'Geändert' => 'changed', 'Verbessert' => 'improved', 'Behoben' => 'fixed' }.freeze
    # prompt.md's heading for the section that lists the improved areas, one per list item
    SECURITY_SECTION = 'Sicherheit'
    HEADING_TAGS = ['h1', 'h2', 'h3', 'h4', 'h5', 'h6'].freeze

    # The index lists the modules in these #kind groups, in this order; an engine of any other kind,
    # such as datacycle-alloy-adapter, comes after them.
    LISTING_ORDER = [:project, :core, :schema, :feature, :connector].freeze

    attr_reader :slug, :path

    # Groups the modules by LISTING_ORDER and sorts each group by title: the order a reader looks for
    # a module in, not the override order DataCycleCore.root_paths is sequenced in. Titles compare
    # case-insensitively, with umlauts next to their base letter: a byte-wise sort would put
    # `dataCycle CONNECTOR Toursprung` ahead of `dataCycle CONNECTOR dC Sync`, and
    # `dataCycle CONNECTOR Öko-Modellregionen` after `dataCycle CONNECTOR WinTop`.
    def self.all
      DataCycleCore.root_paths
        .filter_map { |root| new(root:) if File.exist?(root.join(FILE_NAME)) }
        .sort_by { |notes| [LISTING_ORDER.index(notes.kind) || LISTING_ORDER.size, I18n.transliterate(notes.title.downcase)] }
    end

    def self.find(slug)
      all.find { |notes| notes.slug == slug }
    end

    # Read once per process: the files change only with a deploy, and the menu asks on every page
    # whether a module has a release the current user has not been shown (SeenVersions#anything_unread?).
    #
    # @return [Hash{String => String}] each module's newest version by slug,
    #   `{ 'project' => '26.11.02', 'data-cycle-core' => '26.11.01' }`
    def self.newest_versions
      @newest_versions ||= all.to_h { |notes| [notes.slug, notes.version] }.compact
    end

    def initialize(root:)
      @path = root.join(FILE_NAME)
      @slug = root == Rails.root ? PROJECT_SLUG : File.basename(root)
    end

    # Core is found by its root, as its directory is data-cycle-core where a host vendors it and
    # datacycle-core in core's own CI checkout.
    #
    # @return [Symbol, nil] :project, :core, or the kind a vendored engine's directory name carries
    #   after `datacycle-`: :schema for datacycle-schema-vcloud, nil for datacycle-alloy-adapter
    def kind
      return :project if slug == PROJECT_SLUG
      return :core if path.dirname == DataCycleCore::Engine.root

      LISTING_ORDER.find { |kind| slug.start_with?("datacycle-#{kind}-") }
    end

    def title
      file_title.presence || slug.titleize
    end

    # The newest release's version, for the badge beside the module's name.
    def version
      releases.first&.version
    end

    # Every `## <version> - <date>` section, newest first as the file lists them, each with its
    # heading kept apart from its body so the page can fold a release under it.
    #
    # Text above the first version heading is left out: the generator writes none, and its next
    # run would prepend the new release above that text, filing it under the new release anyway.
    #
    # @return [Array<Release>]
    def releases
      @releases ||= body.split(/^(?=\#\# )/).filter_map do |section|
        heading = section[/\A\#\# (.*)$/, 1]&.strip
        next if heading.nil?

        Release.new(heading:, html: tag_labels(DataCycleCore::Static::Markdown.to_html(section.sub(/\A.*\R*/, ''), escape_html: true)))
      end
    end

    # The releases listed above +version+. Where +version+ is not listed - a module the user has never
    # been shown, or a version a rolled-back deploy took out of the file - the newest release alone:
    # a first visit would otherwise open the module's whole history.
    #
    # @param version [String, nil] `26.11.01`, the newest version of this module the user has been shown
    # @return [Array<Release>] newest first
    def releases_since(version)
      releases.first(releases.index { |release| release.version == version } || 1)
    end

    private

    # prompt.md labels every highlight with its audience and category and every entry with its type
    # and category, each as text in front of what it describes, and lists the improved security
    # areas one per item; the page sets the labels apart and shows the areas as tags.
    def tag_labels(html)
      fragment = Nokogiri::HTML5.fragment(html)

      fragment.css('h4 + p').each { |paragraph| tag_highlight(paragraph) }
      fragment.css('li').each { |entry| tag_entry(entry) }
      fragment.css('h4').each { |heading| box_highlight(heading) }
      fragment.css('h3').each { |heading| tag_security_areas(heading) if heading.text.strip == SECURITY_SECTION }

      fragment.to_html
    end

    # The lists of the security section, up to the next heading, hold one area per item.
    def tag_security_areas(heading)
      heading.xpath('following-sibling::*')
        .take_while { |node| HEADING_TAGS.exclude?(node.name) }
        .select { |node| node.name == 'ul' }
        .each { |list| list['class'] = 'release-notes-areas' }
    end

    # `#### <title>` over `_<audience> · <category>_` renders as <h4>, then
    # <p><em>Redaktion · KI</em><br>text</p>: the <em> line moves into the heading as a label of
    # its own. An <em> the paragraph's text runs on from is emphasis, not that line.
    def tag_highlight(paragraph)
      label = paragraph.children.first
      return unless label&.name == 'em' && label.text.include?('·') && (label.next_sibling.nil? || label.next_sibling.name == 'br')

      parts = label.text.split('·').map(&:strip).reject(&:empty?)
      heading = paragraph.previous_element
      heading.add_child(paragraph.document.create_text_node(' '))
      heading.add_child(paragraph.document.create_element('span', parts.join(' · '), class: 'release-notes-label'))

      label.next_sibling&.remove
      label.remove
      paragraph.children.first.content = paragraph.children.first.content.lstrip if paragraph.children.first&.text?
      paragraph.remove if paragraph.text.strip.empty?
    end

    # `- **Neu** (KI): text` renders as <li><strong>Neu</strong> (KI): text</li>, which becomes a
    # coloured `Neu` badge beside `KI text`, the category a label of its own - two parts, so the
    # text wraps clear of the badge.
    def tag_entry(entry)
      type = entry.children.first
      rest = type&.next_sibling
      return unless type&.name == 'strong' && rest&.text? && (category = rest.content[ENTRY_CATEGORY, 1])

      document = entry.document
      text = document.create_element('span', class: 'release-notes-entry')
      text.add_child(document.create_element('span', category.strip, class: 'release-notes-label'))
      rest.content = " #{rest.content.sub(ENTRY_CATEGORY, '')}"
      [rest, *rest.xpath('following-sibling::node()')].each { |node| text.add_child(node) }

      type.replace(document.create_element('span', type.text, class: "release-notes-type release-notes-type--#{ENTRY_TYPES.fetch(type.text, 'other')}"))
      entry.add_child(text)
    end

    # A highlight is its heading and everything below it up to the next heading. Each goes into a
    # block of its own, and the blocks of one section share a box.
    def box_highlight(heading)
      document = heading.document
      block = document.create_element('div', class: 'release-notes-highlight')
      heading.add_previous_sibling(block)
      [heading, *heading.xpath('following-sibling::node()').take_while { |node| HEADING_TAGS.exclude?(node.name) }]
        .each { |node| block.add_child(node) }

      box = block.previous_element
      unless box&.[]('class') == 'release-notes-highlights'
        box = document.create_element('div', class: 'release-notes-highlights')
        block.add_previous_sibling(box)
      end
      box.add_child(block)
    end

    # Without the `# ` title: both pages print #title themselves - the index as the accordion
    # label, the module page as its heading - so the file's own would render a second time.
    def body
      File.read(path).sub(/\A\s*\#[ \t]+.*\R+/, '')
    end

    # The `# ` line, read no further than the first version heading: the title stands above it
    # where there is one, so a file that lost its title falls back to the slug rather than being
    # read to the end looking for one.
    def file_title
      return @file_title if defined?(@file_title)

      @file_title = File.foreach(path) do |line|
        break line.delete_prefix('#').strip if line.start_with?('# ')
        break if line.start_with?('## ')
      end
    end
  end
end
