# frozen_string_literal: true

module DataCycleCore
  module ConceptTestHelper
    def build_concept(concept_scheme, name, parent_concept: nil)
      concept = DataCycleCore::Concept.new(concept_scheme:, parent_concept:)
      I18n.available_locales.each { |locale| I18n.with_locale(locale) { concept.name = name } }
      concept.save!
      concept.reload
    end
  end
end

ActiveSupport.on_load(:active_support_test_case) { include DataCycleCore::ConceptTestHelper }
