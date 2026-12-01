# frozen_string_literal: true

module DataCycleCore
  module MasterData
    module Templates
      # The checks of a template's duplicate rule settings (#47886) that TemplateHeaderContract
      # cannot make: they need the template's properties or the configured external systems.
      module DuplicateCandidateValidation
        # The embedding duplicate rule (#47886) pairs two contents only if they share an occurrence of
        # this schedule property. It reads a name that is no schedule property of the template as no
        # condition at all, which would turn the separate dates of a series into duplicates of each
        # other.
        def validate_overlapping_schedule!(template, prefix)
          name = template&.dig(:features, :duplicate_candidate, :parameters, :overlapping_schedule)
          return unless name.is_a?(::String) && name.present?

          type = template.dig(:properties, name.to_sym, :type)&.to_s
          return if type == 'schedule'

          found = type.nil? ? 'no property' : "a property of type #{type}"
          @errors.push("#{[*prefix, :features, :duplicate_candidate, :parameters, :overlapping_schedule].join('.')} => #{name.inspect} is #{found} of this template, it has to name one of type schedule")
        end

        # The header contract sees no external systems; their names are read once, for the first
        # template that names a judge.
        def validate_duplicate_judge!(template, prefix)
          judge = template&.dig(:features, :duplicate_candidate, :judge)
          return unless judge.is_a?(::String) && judge.present?

          @external_system_names ||= ImportExternalSystems.configured_names
          error = DataCycleCore::Feature::DuplicateCandidate.judge_error(judge, @external_system_names)
          @errors.push("#{[*prefix, :features, :duplicate_candidate, :judge].join('.')} => #{error}") if error.present?
        end
      end
    end
  end
end
