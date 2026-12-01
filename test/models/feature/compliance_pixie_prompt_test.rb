# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # These tests pin prompt inputs and output instructions, not live model quality. The fixture
  # preserves published DE claims, labeled EN translations and fictional clean controls.
  class CompliancePixiePromptTest < ActiveSupport::TestCase
    OUTPUT_INSTRUCTIONS = ['quote', 'rule', 'explanation', 'suggestion', 'needs_evidence', '{"findings": []}', 'Markdown', '**'].freeze

    test 'EmpCo prompts cover the accepted examples and name all four rule categories by their keys' do
      fixture = JSON.parse(File.read(DataCycleCore::Engine.root.join('test/fixtures/compliance_pixie/empco_acceptance.json')))

      assert_equal 16, fixture['cases'].length

      [:de, :en].each do |locale|
        check = Feature::CompliancePixie.checks(nil, nil, locale)['empco']

        assert_equal(locale == :de ? 'EmpCo-Prüfung' : 'EmpCo check', check['title'])
        assert_equal 'fa-leaf', check['icon']
        prompt = check['prompt']

        fixture['cases'].select { |example| example['locale'] == locale.to_s && example['expected']['finding_count'] == 1 }.each do |example|
          assert_includes prompt, example['text']
        end
        assert_equal ['1.', '2.', '3.', '4.'], prompt.scan(/^\d\./)
        OUTPUT_INSTRUCTIONS.each do |instruction|
          assert_includes prompt, instruction
        end
        rules = check['rules'].to_h.stringify_keys

        assert_equal ['general_unsupported', 'offset_neutrality', 'own_label', 'whole_for_part'], rules.keys
        rules.each_key { |rule| assert_includes prompt, rule }
        assert_empty fixture['cases'].filter_map { |example| example['expected']['rule_family'] } - rules.keys
        formatted = format(prompt, locale: 'TEXT_LANGUAGE', ui_locale: 'UI_LANGUAGE')

        assert_includes formatted, 'TEXT_LANGUAGE'
        assert_includes formatted, 'UI_LANGUAGE'
        assert_not_includes formatted, '%{'
      end
    end

    test 'acceptance fixtures distinguish positive findings from clean controls without fabricated quality results' do
      fixture = JSON.parse(File.read(DataCycleCore::Engine.root.join('test/fixtures/compliance_pixie/empco_acceptance.json')))
      positives, clean = fixture['cases'].partition { |example| example['expected']['finding_count'] == 1 }

      assert_equal 8, positives.length
      assert_equal 8, clean.length
      positives.each do |example|
        assert_same true, example['expected']['quote_exact_substring']
        assert_same true, example['expected']['needs_evidence']
        assert_includes example['text'], example['expected']['preferred_quote']
      end
      clean.each { |example| assert_equal 0, example['expected']['finding_count'] }
      assert_equal(4, positives.count { |example| example.dig('provenance', 'kind') == 'exact_source' })
      assert_match(/Pending/, fixture['live_quality_acceptance'])
    end
  end
end
