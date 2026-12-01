# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class DuplicateCandidateHelperTest < ActionView::TestCase
    include DataCycleCore::DuplicateCandidateHelper
    include DataCycleCore::UiLocaleHelper

    test 'duplicate_score_tag is nil without candidates' do
      assert_nil duplicate_score_tag(nil)
      assert_nil duplicate_score_tag([])
    end

    test 'duplicate_score_tag shows the highest score and a tooltip with all candidates' do
      candidates = [
        struct_double(score: 50, duplicate_method: 'manual'),
        struct_double(score: 90, duplicate_method: 'only_title')
      ]

      html = duplicate_score_tag(candidates)

      assert_includes html, '>90</b>'
      assert_includes html, 'data-dc-tooltip'
      assert_not_includes html, I18n.t('duplicate.judgement_reason', locale: active_ui_locale)
    end

    test 'duplicate_score_tag labels a method no rule defines by its identifier' do
      tooltip = Nokogiri::HTML5.fragment(duplicate_score_tag([struct_double(score: 90, duplicate_method: 'retired_rule')])).at('b')['data-dc-tooltip']

      assert_includes tooltip, 'retired_rule:'
    end

    # #47886: a pair a language model confirmed shows why, once, however many methods found it.
    test 'duplicate_score_tag shows the reason of a judged pair in its tooltip' do
      reason = 'Gleiche Adresse, <b>gleiche</b> Beschreibung.'
      candidates = [
        struct_double(score: 92, duplicate_method: 'only_title', reason:),
        struct_double(score: 80, duplicate_method: 'name_similarity', reason:)
      ]

      tooltip = Nokogiri::HTML5.fragment(duplicate_score_tag(candidates)).at('b')['data-dc-tooltip']

      assert_equal 1, tooltip.scan(I18n.t('duplicate.judgement_reason', locale: active_ui_locale)).size
      assert_includes tooltip, '&lt;b&gt;gleiche&lt;/b&gt;', 'the reason is escaped, it is model output'
    end
  end
end
