# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Placement against the shared fixture (test/fixtures/compliance_pixie/placement_cases.json),
  # whose expected markup is written by hand. #select_findings applies a selection the way the
  # review modal does it, on the marked DOM: a selected marker becomes its suggestion as text, any
  # other marker gives back its original text.
  class CompliancePixiePlacementTest < ActiveSupport::TestCase
    PLACEMENT = Feature::CompliancePixie::FindingPlacement
    CASES = JSON.parse(File.read(Engine.root.join('test/fixtures/compliance_pixie/placement_cases.json')))['cases']

    def place(example)
      PLACEMENT.new(source: example['source'], editor_kind: example['editor_kind'], editor_size: example['editor_size']).place(example['findings'])
    end

    def select_findings(marked_html, findings, selected)
      fragment = Nokogiri::HTML5.fragment(marked_html)
      fragment.css("span.#{PLACEMENT::MARKER_CLASS}").each do |marker|
        finding = findings.find { |candidate| candidate['id'] == marker['data-finding'] }
        replacement = selected.include?(finding['id']) ? Nokogiri::XML::Text.new(finding['suggestion'], fragment.document) : marker.children
        marker.replace(replacement)
      end
      fragment.to_html
    end

    CASES.each do |example|
      test "fixture: #{example['name']}" do
        result = place(example)

        assert_equal example['marked_html'], result[:marked_html]
        assert_equal(example['placements'], result[:findings].map { |finding| finding.values_at('id', 'placement', 'manual_reason') })
        # a rich original is what the unselected markers restore; a plain one is the string itself
        expected_original = example['editor_kind'] == 'rich_text' ? select_findings(result[:marked_html], result[:findings], []) : example['source']

        assert_equal expected_original, result[:original_html]
        example['selections'].each do |selection|
          assert_equal selection['html'], select_findings(result[:marked_html], result[:findings], selection['selected'])
        end
      end
    end

    test 'findings keep their model fields and are selectable only when marked with a suggestion' do
      example = CASES.find { |candidate| candidate['name'].start_with?('an overlapping') }
      result = place(example)

      assert_equal ['nachhaltiges Hotel', 'Hotel'], result[:findings].first.values_at('quote', 'suggestion')
      assert_equal [true, false, false], result[:findings].pluck('selectable')
    end

    test 'placement does not change the findings it is given' do
      findings = [{ 'quote' => 'grün' }]
      PLACEMENT.new(source: '<p>grün</p>', editor_kind: 'rich_text').place(findings)

      assert_equal [{ 'quote' => 'grün' }], findings
    end

    test 'a finding without a suggestion string is marked but not selectable' do
      result = PLACEMENT.new(source: '<p>grün und grün</p>', editor_kind: 'rich_text').place([{ 'quote' => 'grün', 'suggestion' => nil }, { 'quote' => 'grün', 'suggestion' => '' }])

      assert_equal([['marked', false], ['marked', true]], result[:findings].map { |finding| finding.values_at('placement', 'selectable') })
    end

    test 'markup nested beyond the parser limit is refused, not a server error' do
      error = assert_raises(Feature::CompliancePixie::RequestError) do
        PLACEMENT.new(source: "#{'<b>' * 500}grün", editor_kind: 'rich_text').place([])
      end

      assert_equal 'invalid_request', error.code
    end

    test 'a blank or missing quote is not found' do
      result = PLACEMENT.new(source: '<p>grün</p>', editor_kind: 'rich_text').place([{ 'quote' => '  ' }, {}])

      assert_equal([['manual_only', 'not_found']] * 2, result[:findings].map { |finding| finding.values_at('placement', 'manual_reason') })
    end
  end
end
