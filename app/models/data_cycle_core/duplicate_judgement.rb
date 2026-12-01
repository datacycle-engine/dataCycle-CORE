# frozen_string_literal: true

module DataCycleCore
  # What a language model answered about a duplicate candidate pair (#47886): whether the two
  # contents are one (confirmed), how sure it is and why. One row per unordered pair (thing_ids, as
  # on thing_duplicates) and rule that asked (duplicate_method), whichever end of the pair was
  # checked; it goes when either content does.
  #
  # The columns besides the answer record what it was given - the judge system, model, prompt
  # version, the digest of both representations, their schedules and their distance - so the
  # duplicate check can tell a stored answer that still applies from one that would have to be
  # asked again. The duplicate_candidates view shows the reason of a confirmed pair on the row of
  # the rule that asked (duplicate_method), so only while that rule pairs the two.
  class DuplicateJudgement < ApplicationRecord
    belongs_to :thing, class_name: 'DataCycleCore::Thing'
    # the other content of the pair, named as on ThingDuplicate
    belongs_to :duplicate, class_name: 'DataCycleCore::Thing', foreign_key: :thing_duplicate_id, inverse_of: false
    belongs_to :external_system, class_name: 'DataCycleCore::ExternalSystem'

    # @param thing [DataCycleCore::Thing, String] one end of the pair, or its id
    # @param other [DataCycleCore::Thing, String] the other end, or its id
    # @return [ActiveRecord::Relation] the judgements of the pair, one per rule that asked, whichever
    #   end they were stored from
    scope :for_pair, ->(thing, other) { for_pairs(thing, [other]) }

    # The judgements of +thing+ with each of +others+, looked up by the unordered pair the unique
    # index index_duplicate_judgements_on_thing_ids_and_duplicate_method begins with.
    # where(thing_ids: [...]) would read the list as one uuid[] value of the column, not as pairs,
    # hence the IN of quoted array literals; their ids are ordered in lower case, as Postgres orders
    # uuids by their bytes.
    #
    # @param thing [DataCycleCore::Thing, String] the content, or its id
    # @param others [Array<DataCycleCore::Thing, String>] the contents it is paired with, or their ids
    # @return [ActiveRecord::Relation]
    scope :for_pairs, lambda { |thing, others|
      id = (thing.try(:id) || thing).to_s.downcase
      pairs = Array.wrap(others).map { |other| Arel::Nodes::Quoted.new("{#{[id, (other.try(:id) || other).to_s.downcase].minmax.join(',')}}") }

      pairs.empty? ? none : where(Arel::Nodes::In.new(arel_table[:thing_ids], pairs))
    }

    # @param thing [DataCycleCore::Thing, String] the content, or its id
    # @return [ActiveRecord::Relation] the judgements of every pair +thing+ is part of
    scope :of, lambda { |thing|
      id = thing.try(:id) || thing

      where(thing_id: id).or(where(thing_duplicate_id: id))
    }
  end
end
