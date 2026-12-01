# frozen_string_literal: true

module DataCycleCore
  module ConceptTestHelper
    def build_concept(concept_scheme, name, parent_concept: nil)
      concept = DataCycleCore::Concept.new(concept_scheme:, parent_concept:)
      I18n.available_locales.each { |locale| I18n.with_locale(locale) { concept.name = name } }
      concept.save!
      concept.reload
    end

    # The `related` link a mapping is: +mapping+ then classifies every content +mapped+ classifies.
    def create_mapping(mapping, mapped)
      DataCycleCore::ConceptLink.create!(parent: mapping, child: mapped, link_type: DataCycleCore::ConceptLink::LINK_TYPE_RELATED)
    end

    # Writes the concept_contents row a content save would, so the triggers regenerate the content's
    # collected_concept_contents - under any relation, including two for the same concept.
    def classify(thing, concept, relation: 'universal_classifications')
      DataCycleCore::ConceptContent.create!(content_data: thing, concept:, relation:)
    end

    # @return [Array<Array(String, String)>] [relation, link_type] of every collected_concept_contents
    #   row of +thing+ for +concept+, sorted by relation
    def collected_link_types(thing, concept)
      DataCycleCore::CollectedConceptContent.where(thing_id: thing.id, concept_id: concept.id).order(:relation).pluck(:relation, :link_type)
    end

    # A scheme as the dC-Sync left it before Redmine #52971. ConceptScheme now gives a new scheme of
    # an external system its name as key and refuses a second one of that name, hence the throwaway key.
    def keyless_concept_scheme(name, external_system_id:)
      DataCycleCore::ConceptScheme.create!(name:, external_system_id:, external_key: SecureRandom.hex(8)).tap { |cs| cs.update_columns(external_key: nil) }
    end
  end
end

ActiveSupport.on_load(:active_support_test_case) { include DataCycleCore::ConceptTestHelper }
