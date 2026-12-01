# frozen_string_literal: true

module DataCycleCore
  module Feature
    class CompliancePixie < Base
      # Validates a check's model answer. Only quote is required, since a finding without it cannot
      # be shown against the text; every other field may be missing or null, and keys the prompt
      # did not ask for are dropped from the result rather than failing the whole answer. A wrong
      # type (a numeric quote, a string needs_evidence) fails it: that answer is not cached.
      class ResponseContract < Dry::Validation::Contract
        json do
          required(:findings).array(:hash) do
            required(:quote).filled(:string)
            optional(:rule).maybe(:string)
            optional(:explanation).maybe(:string)
            optional(:suggestion).maybe(:string)
            optional(:needs_evidence).maybe(:bool)
          end
        end
      end
    end
  end
end
