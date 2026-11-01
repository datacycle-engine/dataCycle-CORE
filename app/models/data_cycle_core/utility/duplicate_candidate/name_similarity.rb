# frozen_string_literal: true

module DataCycleCore
  module Utility
    module DuplicateCandidate
      class NameSimilarity < Base
        PARAMETERS = ['name'].freeze

        class << self
          # Both the `%` operator and the reported score compare the current locale on both sides
          # (see Base.same_locale_scope), so a stored score is the similarity of two names that
          # exist in one and the same language. That language is the default locale, because
          # Feature::DuplicateCandidate.find_duplicates pins every recomputation to it: two contents
          # both named "Parkplatz Adolari" in German score 100, and an English reader is shown that
          # 100 beside "Parkplatz Adolari" and "parking space Adolari".
          #
          # @param content [DataCycleCore::Thing] content to find candidates for
          # @return [Array<Hash>, nil] candidate rows scored similarity * 100, nil when the content
          #   has no name in the current locale
          def duplicates(content:, **)
            return if content.name.blank?

            # Base's default threshold, deliberately not `parameters.name_min_score`: this rule
            # predates that key and DataMetricHamming already owns it on templates running both.
            #
            # `to_i` where NameSimilarityAndClassification rounds: this rule has no cap, so an
            # exact name reaches 100 and is merged by `merge_duplicates[100,...]`. Truncating is the
            # direction that cannot turn a 99.6 into one of those.
            similar_name_rows(content).map do |id, _name, similarity|
              { thing_duplicate_id: id, method: identifier, score: (similarity.to_f * 100).to_i }
            end
          end
        end
      end
    end
  end
end
