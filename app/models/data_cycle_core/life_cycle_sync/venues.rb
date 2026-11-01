# frozen_string_literal: true

module DataCycleCore
  class LifeCycleSync
    # The venue phases of LifeCycleSync: the venues the scope's contents link via venue_relation (e.g.
    # content_location) follow them into the archive once no non-archived content links them, and
    # come back when one does again.
    module Venues
      private

      # Runs after the content phases, so the linker check sees the contents' new stages; skipped
      # without a venue relation, which leaves the venues alone.
      def sync_venues
        return if venue_relation.blank?

        archive_orphaned_venues
        unarchive_relinked_venues
      end

      # only venues in the active stage are archived - other stages (e.g. "Entwurf") stay untouched
      def archive_orphaned_venues
        each_venue_in(active_thing_ids) do |venue|
          next if non_archived_linkers_exist?(venue)

          @stats[:venues_archived] += 1 if set_life_cycle(venue, archive_concept.id)
        end
      end

      def unarchive_relinked_venues
        each_venue_in(archived_thing_ids) do |venue|
          next unless non_archived_linkers_exist?(venue)

          @stats[:venues_unarchived] += 1 if set_life_cycle(venue, unarchive_stage_id(venue))
        end
      end

      # venues in the given stage, filtered and loaded per slice of venue_ids: one find_each over all of
      # them sorted the whole id list for every batch, and joining the stage into the venue_ids query
      # left the plan to statistics that lag behind a fresh backfill
      def each_venue_in(stage_thing_ids, &)
        venue_ids.each_slice(BATCH_SIZE) do |slice|
          DataCycleCore::Thing.where(id: slice).where(id: stage_thing_ids).find_each(&)
        end
      end

      # venues = contents referenced by scope contents via venue_relation
      def venue_ids
        @venue_ids ||= DataCycleCore::ContentContent::Link
          .where(relation: venue_relation, content_a_id: scope_search.query.select(:id))
          .distinct
          .pluck(:content_b_id)
      end

      # true if any non-archived content (of any type, any relation) holds a link to the given venue.
      # Links the venue holds itself do not count: content_content_links mirrors those that have an
      # inverse (e.g. its linked_thing as is_linked_to) back onto it, but they say nothing about its use.
      #
      # In a dry run the would-be stage changes from the content phase are simulated on these linker
      # ids: contents that would have been archived do not count, would-be un-archived ones do. Done in
      # Ruby because the simulated ids grow to the whole backlog, which every venue's query would carry.
      def non_archived_linkers_exist?(venue)
        linker_ids = DataCycleCore::ContentContent.where(content_b_id: venue.id).distinct.pluck(:content_a_id)
        return true if linker_ids.any? { |id| @dry_run_unarchived_ids.include?(id) }

        linker_ids.reject! { |id| @dry_run_archived_ids.include?(id) }
        DataCycleCore::Thing.where(id: linker_ids).where.not(in_stage(archive_concept)).exists?
      end

      # correlated with the things row, so a check costs one lookup per linker: `where.not(id:
      # archived_thing_ids)` is a NOT IN, which hashes the whole (ever-growing) archive for every venue
      def in_stage(stage)
        DataCycleCore::ConceptContent
          .where(concept_id: stage.id, relation: attribute_key)
          .where(DataCycleCore::ConceptContent.arel_table[:content_data_id].eq(DataCycleCore::Thing.arel_table[:id]))
          .arel
          .exists
      end

      # ids of things currently archived; a live sub-query so it reflects changes made earlier in the run
      def archived_thing_ids
        DataCycleCore::ConceptContent
          .where(concept_id: archive_concept.id, relation: attribute_key)
          .select(:content_data_id)
      end

      # ids of things in the active stage; a live sub-query like archived_thing_ids
      def active_thing_ids
        DataCycleCore::ConceptContent
          .where(concept_id: active_concept.id, relation: attribute_key)
          .select(:content_data_id)
      end
    end
  end
end
