# frozen_string_literal: true

module DataCycleCore
  module DuplicateCandidateHelper
    # The highest score of a pair, with every method that found it in the tooltip, and the reason a
    # language model gave for confirming the pair (#47886), which the row of the rule that asked
    # carries (DuplicateJudgement).
    #
    # The tooltip goes into the attribute as a plain String: tag leaves an html_safe attribute value
    # as it is, so the escaped reason would come out of the attribute as markup again, and the
    # tooltip renders its text as HTML. Escaped once more by tag, the reason - model output - stays
    # text.
    #
    # @param candidates [Array<DataCycleCore::Thing::DuplicateCandidate>] the rows of one pair
    # @return [ActiveSupport::SafeBuffer, nil]
    def duplicate_score_tag(candidates)
      return if candidates.blank?

      candidates.sort_by! { |c| -c.score.to_i }
      lines = candidates.map do |c|
        safe_join(["#{Utility::DuplicateCandidate::Base.human_name(c.duplicate_method, locale: active_ui_locale)}:", tag.b(c.score.to_i)], ' ')
      end
      lines += candidates.filter_map { |c| c.try(:reason).presence }.uniq.map do |reason|
        safe_join([tag.b(t('duplicate.judgement_reason', locale: active_ui_locale)), reason], ' ')
      end

      tag.b(candidates.first.score.to_i, data: { dc_tooltip: safe_join(lines, tag.br).to_str })
    end
  end
end
