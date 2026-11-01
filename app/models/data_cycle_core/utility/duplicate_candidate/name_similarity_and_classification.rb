# frozen_string_literal: true

module DataCycleCore
  module Utility
    module DuplicateCandidate
      # Pairs contents of the same template whose names are merely similar - a trigram similarity of
      # at least `parameters.similarity_min_score`, 0.8 by default - and that share a concept of the
      # configured trees.
      #
      # The rule Redmine #37010 asks for. "Auenhütte Hirschegg" and "Auenhütte, Hirschegg" are one
      # place written two ways, and every rule comparing the name with SQL equality reads them as
      # two names. pg_trgm ignores the punctuation and scores the pair 1.0, which is also why the
      # score is capped: reported as 100 it would be merged unattended by
      # `dc:duplicates:merge_duplicates[100,...]`, and at MAX_INEXACT_SCORE it reaches the detail
      # page and leaves the decision with an editor.
      #
      # The shared concept (Base.shared_concept_ids) is the other half of the rule: similarity alone
      # would pair every same-named place in the country, and the Feratel place concept is what
      # keeps "Pfarrkirche" in Hirschegg apart from "Pfarrkirche" in Oberlech.
      #
      # Configure it beside OnlyNameAndClassification rather than instead of it: a character
      # identical pair is the one case this rule does reach 100 for, so on its own it would be a
      # rule that can trigger the automatic merge.
      #
      #   :duplicate_candidate:
      #     :allowed: true
      #     :tree_labels:
      #       - Feratel - Orte
      #     :module:
      #       - OnlyNameAndClassification
      #       - NameSimilarityAndClassification
      #     :parameters:
      #       :similarity_min_score: 0.8
      class NameSimilarityAndClassification < Base
        PARAMETERS = ['name'].freeze
        # the highest score dc:duplicates:merge_duplicates[100,...] leaves alone
        MAX_INEXACT_SCORE = 99

        class << self
          # The template's classification properties count as parameters too: a shared concept is
          # half the rule, so a change to one has to enqueue the candidate recalculation (see
          # Feature::DataHash::DuplicateCandidate#affected_by_change?).
          #
          # @param content [DataCycleCore::Thing, nil] content the parameters are asked for
          # @return [Array<String>] attribute names whose change recomputes the candidates
          def parameters(content: nil, **)
            self::PARAMETERS + Array.wrap(content&.classification_property_names)
          end

          # The name half is locale bound like every other name rule (see Base.same_locale_scope);
          # the concept half is untranslated.
          #
          # @param content [DataCycleCore::Thing] content to find candidates for
          # @return [Array<Hash>, nil] candidate rows scored similarity * 100, capped at 99 unless
          #   the two names are character identical; nil when the content has no name in the current
          #   locale or carries no concept of the configured trees
          def duplicates(content:, **)
            return if content.name.blank?

            concept_ids = shared_concept_ids(content)
            return if concept_ids.blank?

            rows = similar_name_rows(content, threshold: similarity_min_score(content)) do |scope|
              scope.where(id: DataCycleCore::ConceptContent.with_concept_ids(concept_ids).select(:content_data_id))
            end

            rows.map { |id, name, similarity| { thing_duplicate_id: id, method: identifier, score: score_for(name, similarity, content.name) } }
          end

          private

          # Its own key rather than DataMetricHamming's `name_min_score`: there the trigram
          # similarity only narrows the candidates and `content_min_score` decides the score
          # (data_metric_hamming.rb:36 and :53), so a template running both rules wants a wider
          # value there than the threshold this rule scores on. Values outside 0 < x <= 1 are
          # rejected at import by MasterData::Templates::TemplateHeaderContract.
          #
          # Deliberately without DataMetricHamming#duplicate_parameter's `feature.enabled?` guard:
          # `:duplicate_candidate: :enabled:` defaults to false in features.yml, so that guard makes
          # the template's own setting depend on a global flag these rules do not otherwise consult.
          #
          # @return [Object, nil] whatever the template configured, nil when it names none
          def similarity_min_score(content)
            feature.configuration(content).dig('parameters', 'similarity_min_score')
          end

          # Two equal strings score 1.0, and so do the ticket's comma variants - the cap therefore
          # turns on the names themselves rather than on their similarity. `round` rather than
          # NameSimilarity's `to_i`: pg_trgm returns a real, so a similarity of exactly the
          # configured threshold can arrive as 0.58 and truncate to 57, below the bound it was
          # tuned to. Rounding is safe here only because the cap keeps the result off 100.
          #
          # @return [Integer] 100 for a character identical name, otherwise similarity * 100 capped
          #   at MAX_INEXACT_SCORE
          def score_for(name, similarity, subject_name)
            return 100 if name == subject_name

            [(similarity.to_f * 100).round, MAX_INEXACT_SCORE].min
          end
        end
      end
    end
  end
end
