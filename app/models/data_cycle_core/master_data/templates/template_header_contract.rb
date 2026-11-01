# frozen_string_literal: true

module DataCycleCore
  module MasterData
    module Templates
      class TemplateHeaderContract < DataCycleCore::MasterData::Contracts::GeneralContract
        json do
          required(:data).hash do
            required(:name).value(:string)
            required(:type).value(:string, eql?: 'object')
            required(:content_type).value(:string, included_in?: ['embedded', 'entity', 'container'])
            required(:schema_ancestors).value(:array)
            optional(:boost).value(:integer)
            optional(:features).hash do
              optional(:duplicate_candidate).hash do
                optional(:allowed).value(:bool)
                optional(:parameters).hash
                required(:module) { str? | (array? & each(:string)) }
              end
            end

            required(:properties).hash do
              required(:id).value(:hash)
              required(:external_key).value(:hash)
              required(:dummy).value(:hash)
            end

            optional(:api).hash do
              optional(:type) { str? | (array? & each(:string)) }
            end
          end
        end

        rule(:data) do
          next unless key? && value.present? && value.is_a?(::Hash)

          key.failure(:missing_schema_type_or_ancestors) unless value.key?(:schema_type) ||
                                                                value.key?(:schema_ancestors)
        end

        rule('data.features.duplicate_candidate.module').validate(:duplicate_candidate_module)

        # `similarity_min_score` is a trigram similarity, the 0 .. 1 domain
        # `pg_trgm.similarity_threshold` takes, while the rest of the duplicate feature speaks the
        # 0-100 scale (`dc:duplicates:merge_duplicates[100,...]`) - so `similarity_min_score: 80` is
        # the natural way to get it wrong. Utility::DuplicateCandidate::Base.supported_threshold
        # falls back at runtime rather than aborting every save of the template, which leaves the
        # template author with a setting that had no effect and nothing saying so.
        rule('data.features.duplicate_candidate.parameters') do
          next unless key? && value.is_a?(::Hash) && value.key?(:similarity_min_score)

          score = value[:similarity_min_score]
          next if score.is_a?(::Numeric) && score.positive? && score <= 1

          key.failure("similarity_min_score #{score.inspect} is not a trigram similarity, it has to be greater than 0 and at most 1 (e.g. 0.8)")
        end
      end
    end
  end
end
