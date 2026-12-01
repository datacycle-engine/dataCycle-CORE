# frozen_string_literal: true

# Redmine #52535: Concept#destroy left the children of a deleted concept behind without a `broader`
# link - out of the tree, yet still classifying their contents - although the delete dialog had
# announced that they go along ("Diese werden mitgelöscht!"). Each of them goes now, with its
# subtree, through destroy! so that its contents are reindexed and webhooked like after any delete.
# Deleting a concept strips its id from every collection's parameters, and a concept list left empty
# matches every content (.claude/traps/security.md): an orphan whose subtree holds the last concept
# of a list stays, with a warning, until a person has fixed that filter. Every collection losing an
# id is logged.
#
# collected_concept_contents is then rebuilt once over every thing, which repairs the
# concept_scheme_id a scheme change left behind and the link_type 20261102115305 derives
# deterministically now. In batches, each committed on its own: this runs after the restart with jobs
# writing, and an interrupted run is simply run again.
class DestroyOrphanedConcepts < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  CCC_BATCH_SIZE = 1_000
  # db:migrate:data runs a data migration once, so a second run goes through the runner
  RUN_AGAIN = %(bin/rails runner "require DataCycleCore::Engine.root.join('db/data_migrate/20261102115748_destroy_orphaned_concepts').to_s; DestroyOrphanedConcepts.new.up")

  def up
    return say('concepts do not exist yet') unless table_exists?(:concepts)

    destroy_orphaned_concepts
    rebuild_collected_concept_contents
  end

  # Irreversible: the destroyed concepts are kept in concept_histories, and the rebuild only repairs.
  def down
  end

  private

  # In the order of their ids, each checked against the collections as they are by then, so two
  # orphans sharing one list cannot empty it between them: the second one stays. The warnings come
  # last, once every list a kept orphan holds the last concept of is known.
  def destroy_orphaned_concepts
    orphans = DataCycleCore::Concept.where.missing(:parent_concept_link).reorder(:id).to_a
    say("destroying #{orphans.size} concept(s) without a broader link, each with its subtree")

    kept = orphans.select do |orphan|
      subtree_ids = orphan.linked_subtree_ids
      collections = collections_listing(subtree_ids)
      next true if collections.any? { |collection| empties_a_concept_list?(collection, subtree_ids) }

      destroy_and_report(orphan, subtree_ids, collections)
      false
    end

    kept.each { |orphan| warn_about_kept(orphan) }
  end

  def destroy_and_report(orphan, subtree_ids, collections)
    content_count = DataCycleCore::ConceptContent.where(concept_id: subtree_ids).distinct.count(:content_data_id)
    say("#{orphan.id} (#{orphan.internal_name}): #{subtree_ids.size} concept(s), classifying #{content_count} content(s)", true)
    orphan.destroy!

    collections.each { |collection| say("collection #{collection_label(collection)} loses it", true) }
  end

  # The collections whose top-level `v` lists hold one of +concept_ids+, the lists
  # Collection.remove_concept_id_from_parameters strips a destroyed concept from - named or not, API
  # endpoints included, unlike StoredFilter.used_by_classification, which lists named ones only.
  # Matched on the list elements: with one ILIKE pattern per id PostgreSQL dropped the trigram index,
  # and 2,000 ids took 12.9 s on Zillertal's 2,919 collections instead of 5 ms.
  def collections_listing(concept_ids)
    DataCycleCore::Collection.where(<<~SQL.squish, concept_ids:).to_a
      EXISTS (
        SELECT 1
        FROM jsonb_array_elements(CASE jsonb_typeof(collections.parameters) WHEN 'array' THEN collections.parameters ELSE '[]' END) filter,
          jsonb_array_elements_text(CASE jsonb_typeof(filter -> 'v') WHEN 'array' THEN filter -> 'v' ELSE '[]' END) listed(concept_id)
        WHERE listed.concept_id = ANY (ARRAY[:concept_ids]::text[])
      )
    SQL
  end

  # Collection.remove_concept_id_from_parameters only edits the `v` lists of top-level filters, so
  # those are the lists the destroy of +concept_ids+ can leave empty.
  def empties_a_concept_list?(collection, concept_ids)
    Array.wrap(collection.parameters).any? { |filter| filter.is_a?(Hash) && filter['v'].is_a?(Array) && filter['v'].present? && (filter['v'] - concept_ids).empty? }
  end

  # Destroying a kept orphan by hand could still empty a list it shares with another kept one, so the
  # warning has this migration run again, which checks every orphan anew.
  def warn_about_kept(orphan)
    subtree_ids = orphan.linked_subtree_ids
    labels = collections_listing(subtree_ids).select { |collection| empties_a_concept_list?(collection, subtree_ids) }.map { |collection| collection_label(collection) }
    say("#{orphan.id} (#{orphan.internal_name}): kept - WARNING: its subtree holds the last concept of a list in collection(s) #{labels.join(', ')}, which would then match every content; fix those filters, then run this migration again: #{RUN_AGAIN}", true)
  end

  def collection_label(collection)
    "#{collection.id} (#{collection.name.presence || 'unnamed'}#{', api' if collection.api})"
  end

  def rebuild_collected_concept_contents
    say_with_time('rebuilding collected_concept_contents of every thing') do
      DataCycleCore::Thing.in_batches(of: CCC_BATCH_SIZE).sum do |things|
        thing_ids = things.ids
        ActiveRecord::Base.transaction { DataCycleCore::Feature::TransitiveClassificationPath.rebuild_ccc!(thing_ids) }
        thing_ids.size
      end
    end
  end
end
