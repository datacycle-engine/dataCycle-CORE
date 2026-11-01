# frozen_string_literal: true

module DataCycleCore
  class CollectedConceptContent < ApplicationRecord
    belongs_to :thing, class_name: 'DataCycleCore::Thing'
    belongs_to :concept
    belongs_to :concept_scheme

    # #47172/#50677: `hidden` marks a row whose concept only reached this content through a mapping
    # while its scheme is flagged with hidden_mappings - such rows are excluded from all read paths. The
    # exclusion is baked into the scopes that back the display/API associations
    # (full_/related_concept_contents), and is available explicitly (without_hidden) for the raw
    # collected_concept_contents reads.
    # NB: hidden mappings still reach computed attributes, which resolve them via concept_links
    # (Concept#mapped_concepts / #mapped_inverse_concepts) rather than through CCC.
    scope :without_broader, -> { where(link_type: ['direct', 'related'], hidden: false) }
    scope :related, -> { where(link_type: 'related', hidden: false) }
    scope :without_hidden, -> { where(hidden: false) }
    scope :only_hidden, -> { where(hidden: true) }
    scope :for_scheme, ->(cs_name) { includes(:concept_scheme).where(concept_scheme: { name: cs_name }) }
    # Rows whose content lies in +things+ (e.g. an endpoint's query), as a correlated EXISTS.
    # except(UNION_FILTER_EXCEPTS): the union clauses make the query unusable as a subquery;
    # Concept.thing_counts_for_tree performs the same cleanup.
    scope :for_things_in, lambda { |things|
      where(things.where('things.id = collected_concept_contents.thing_id').except(*DataCycleCore::Filter::Common::Union::UNION_FILTER_EXCEPTS).select(1).arel.exists)
    }

    def readonly?
      true
    end

    def self.concepts
      DataCycleCore::Concept.where(id: pluck(:concept_id))
    end
  end
end
