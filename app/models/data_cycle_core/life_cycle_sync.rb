# frozen_string_literal: true

module DataCycleCore
  # Keeps the life-cycle stage (a concept like data_pool / "Inhaltspools", see the life_cycle
  # feature) of scheduled contents (e.g. events) and their linked venues in sync with their
  # schedule dates:
  #
  #   * past contents in the active stage (an event_schedule exists, but no occurrence today or
  #     later) are ARCHIVED (life-cycle stage => archive_name) instead of deleted,
  #   * archived contents whose schedule was moved back into the future are un-archived to their
  #     pre-archive stage from the change history, else to the active stage. Thing#reactivate ("feed
  #     wins") always picks the active stage, but the sync also un-archives what an editor archived
  #     by hand, and a draft archived that way would come back published,
  #   * venues (linked from scope contents via the venue relation, e.g. content_location) in the
  #     active stage are archived only when no non-archived content of any type still links to them,
  #     and un-archived when relinked - without a venue relation, venues are left alone,
  #   * all other stages (e.g. "Entwurf") are never touched by this job - only active <=> archive
  #     transitions are performed.
  #
  # The scope is a Collection (StoredFilter or WatchList) given by id/slug, so the same logic can be
  # reused for any subset of contents (e.g. only one external system). NOTE: the scope collection
  # must not itself exclude archived or active contents, otherwise un-archiving/archiving finds
  # nothing (validate_configuration! guards against this for stored filters).
  #
  # Run via the dc:life_cycle:sync rake task, typically scheduled in the host project,
  # e.g. `bundle exec rake "dc:life_cycle:sync[<collection id, slug or name>]"`.
  class LifeCycleSync
    LIFE_CYCLE_ATTRIBUTE = 'data_pool'
    EVENT_SCHEDULE_RELATION = 'event_schedule'
    BATCH_SIZE = 500

    include Venues

    # @param endpoint_id_or_slug [String] id/slug/name of the Collection (StoredFilter/WatchList) defining the scope
    # @param tree_label [String, nil] concept scheme holding the life-cycle stages
    #   (default: the Feature::LifeCycle config, so the two cannot drift apart)
    # @param archive_name [String, nil] internal_name of the "archived" stage (default: Feature::LifeCycle config)
    # @param active_name [String, nil] internal_name of the stage live contents are in - the one
    #   Thing#reactivate moves contents back to (default: Feature::LifeCycle.active_name)
    # @param event_schedule_relation [String] relation name used for schedule links on scoped contents
    # @param venue_relation [String, nil] relation through which scope contents link their venues
    #   (default: Feature::LifeCycle.venue_relation); without one the venues are left alone
    # @param now [Time, nil] reference time; content is "past" when it has no occurrence on/after now.beginning_of_day
    # @param current_user [DataCycleCore::User, nil] user recorded in the change history; as a system
    #   task the sync skips the set_life_cycle permission check of the editor's stage change - pass a
    #   dedicated user for a cleaner audit trail
    # @param logger [#info, nil] optional logger
    # @param verbose [Boolean] also print progress to stdout
    # @param dry_run [Boolean] only log and count what would change, without writing anything
    def initialize(endpoint_id_or_slug:, tree_label: nil, archive_name: nil, active_name: nil,
                   event_schedule_relation: EVENT_SCHEDULE_RELATION, venue_relation: nil,
                   now: nil, current_user: nil, logger: nil, verbose: false, dry_run: false)
      @endpoint_id_or_slug = endpoint_id_or_slug
      @tree_label = tree_label.presence || DataCycleCore::Feature::LifeCycle.tree_label.presence || 'Inhaltspools'
      @archive_name = archive_name.presence || Array.wrap(DataCycleCore::Feature::LifeCycle.archive_name).first.presence || 'Archiv'
      @active_name = DataCycleCore::Feature::LifeCycle.active_name(nil, active_name)
      @event_schedule_relation = event_schedule_relation
      @venue_relation = venue_relation.presence || DataCycleCore::Feature::LifeCycle.venue_relation
      @now = now || Time.zone.now
      @current_user = current_user
      @logger = logger
      @verbose = verbose
      @dry_run = dry_run
      # would-be changes tracked during a dry run, so the venue phase simulates the content phase
      @dry_run_archived_ids = Set.new
      @dry_run_unarchived_ids = Set.new
      @stats = { archived: 0, unarchived: 0, venues_archived: 0, venues_unarchived: 0, errors: 0 }
    end

    # Performs the life-cycle sync and returns a hash of statistics.
    def call
      validate_configuration!

      log("LifeCycleSync starting (scope: #{collection.name.presence || collection.id}, cutoff: #{cutoff.iso8601}, venues: #{venue_relation || 'left alone'})")
      log('DRY RUN - nothing will be written') if @dry_run
      archive_past_contents
      unarchive_future_contents
      sync_venues
      log("LifeCycleSync finished: #{@stats.inspect}")

      @stats
    end

    private

    # scheduled contents (any event_schedule at all) in the active stage that are not in the future
    # set => their last occurrence is over, archive them. Only active contents are archived - other
    # stages (e.g. "Entwurf") are never touched by this job.
    def archive_past_contents
      candidate_ids = scope_search
        .concept_ids_with_subtree([active_concept.id])
        .query
        .where(id: scheduled_thing_ids)
        .pluck(:id)

      update_life_cycle(candidate_ids - future_ids, :archived) { archive_concept.id }
    end

    # archived contents in the future set again (e.g. date edited back into the future)
    def unarchive_future_contents
      ids = scope_search
        .concept_ids_with_subtree([archive_concept.id])
        .query
        .where(id: future_ids)
        .pluck(:id)

      update_life_cycle(ids, :unarchived) { |thing| unarchive_stage_id(thing) }
    end

    # --- queries -------------------------------------------------------------

    def collection
      @collection ||= DataCycleCore::Collection.by_id_name_slug(@endpoint_id_or_slug).first.tap do |c|
        c.presence&.try(:language=, Array.wrap(I18n.available_locales).map(&:to_s))
      end
    end

    def scope_search
      DataCycleCore::Filter::Search.new(query: collection.things)
    end

    # contents with an event_schedule at all, read from the schedules themselves: occurrences exist
    # only within DataCycleCore.schedule_occurrences_range (by default from a year back), so an
    # occurrence filter would never find the events that ended before that window
    def scheduled_thing_ids
      DataCycleCore::Schedule.where(relation: event_schedule_relation).select(:thing_id)
    end

    # contents in scope with at least one occurrence today or later
    def future_search
      scope_search.schedule_search({ 'from' => cutoff.iso8601 }, event_schedule_relation)
    end

    # future_search plus the schedules starting today or later: one starting beyond the end of the
    # occurrence window has no occurrences either
    def future_ids
      @future_ids ||= future_search.pluck(:id) |
                      scope_search.query.where(id: scheduled_thing_ids.where(dtstart: cutoff..)).pluck(:id)
    end

    # --- mutations -----------------------------------------------------------

    def update_life_cycle(ids, stat_key)
      ids.each_slice(BATCH_SIZE) do |slice|
        DataCycleCore::Thing.where(id: slice).find_each do |thing|
          @stats[stat_key] += 1 if set_life_cycle(thing, yield(thing))
        end
      end
    end

    # sets the life-cycle stage through the write an editor's stage change makes
    # (set_life_cycle_classification, with history); returns true when the value actually changed
    # (set_data_hash returns true even for no-ops, so the applied diff is the reliable signal). A
    # value the template rejects returns false without raising, and counts as an error all the same.
    # So does a content whose template the feature does not allow: that write would skip it and
    # still return true. Candidates are pre-filtered by stage, so a dry run counts each as a change.
    def set_life_cycle(thing, concept_id)
      unless DataCycleCore::Feature::LifeCycle.allowed_attribute_keys(thing).first == attribute_key
        record_error(thing, 'not allowed by the life_cycle feature for this template')
        return false
      end

      if @dry_run
        log("DRY RUN: would set #{attribute_key} => #{concept_id} for #{thing.template_name} #{thing.id}")
        track_dry_run_change(thing, concept_id)
        return true
      end

      return thing.previous_datahash_changes.present? if thing.set_life_cycle_classification(concept_id, @current_user)

      record_error(thing, thing.errors.full_messages.to_sentence)
      false
    rescue StandardError => e
      record_error(thing, e.message)
      false
    end

    def record_error(thing, message)
      @stats[:errors] += 1
      log("Failed to set #{attribute_key} for #{thing.template_name} #{thing.id}: #{message}")
    end

    def track_dry_run_change(thing, concept_id)
      if concept_id == archive_concept.id
        @dry_run_archived_ids << thing.id
      else
        @dry_run_unarchived_ids << thing.id
      end
    end

    # stage to restore on un-archive: the life-cycle stage the thing had before it was archived
    # (newest history version whose value does not contain the archive stage), falling back to
    # the active stage for things without such a version (e.g. imported already archived)
    def unarchive_stage_id(thing)
      pre_archive_stage_id(thing) || active_concept.id
    end

    # queries the history tables directly instead of thing.histories: the association inner-joins
    # translations (would skip untranslated versions) and per-version queries would be an N+1
    def pre_archive_stage_id(thing)
      history_ids = DataCycleCore::Thing::History
        .where(thing_id: thing.id)
        .order(updated_at: :desc, created_at: :desc)
        .pluck(:id)
      return if history_ids.blank?

      stages_by_history = DataCycleCore::ConceptContent::History
        .where(content_data_history_id: history_ids, relation: attribute_key)
        .pluck(:content_data_history_id, :concept_id)
        .group_by(&:first)
        .transform_values { |rows| rows.map(&:last) }

      history_ids.each do |history_id|
        ids = stages_by_history[history_id]
        next if ids.blank? || ids.include?(archive_concept.id)

        # only a stage that still exists (the pre-archive stage may have been deleted since)
        return DataCycleCore::Concept.where(id: ids).pick(:id)
      end

      nil
    end

    # --- helpers -------------------------------------------------------------

    # the concept attribute managed by the life_cycle feature (e.g. data_pool)
    def attribute_key
      @attribute_key ||= DataCycleCore::Feature::LifeCycle.attribute_keys&.first || LIFE_CYCLE_ATTRIBUTE
    end

    def archive_concept
      @archive_concept ||= stage_concept(@archive_name)
    end

    def active_concept
      @active_concept ||= stage_concept(@active_name)
    end

    def stage_concept(internal_name)
      DataCycleCore::Concept.for_tree(@tree_label).find_by(internal_name:)
    end

    def cutoff
      @cutoff ||= @now.beginning_of_day
    end

    attr_reader :event_schedule_relation, :venue_relation

    def validate_configuration!
      raise "Collection not found: #{@endpoint_id_or_slug.inspect}" if collection.blank?
      raise "Concept '#{@archive_name}' not found in concept scheme '#{@tree_label}'" if archive_concept.blank?
      raise "Concept '#{@active_name}' not found in concept scheme '#{@tree_label}'" if active_concept.blank?
      raise 'event_schedule_relation missing!' if event_schedule_relation.blank?
      raise "Scope collection '#{collection.name.presence || collection.id}' excludes '#{@archive_name}' - un-archiving would never find anything" if scope_excludes_stage?(archive_concept)
      raise "Scope collection '#{collection.name.presence || collection.id}' excludes '#{@active_name}' - archiving would never find anything" if scope_excludes_stage?(active_concept)
    end

    # a stored filter scope that hides the archive or active stage would silently break
    # un-archiving/archiving (watch lists are manual member lists and cannot be checked this way).
    # Concept filters are subtree-based, so an exclusion of the stage or an ancestor hides it, and
    # so does an inclusion of other concepts of the life-cycle scheme only, e.g. "Aktuell" alone.
    # A parameter is an inclusion whenever its mode has no FILTER_PREFIX: the UI writes 'i', and a
    # hand-written one may leave the mode out.
    def scope_excludes_stage?(stage)
      return false unless collection.is_a?(DataCycleCore::StoredFilter)

      covering_ids = [stage, *stage.ancestors].map { |concept| concept.id.to_s }
      tree_ids = DataCycleCore::Concept.for_tree(@tree_label).pluck(:id).map(&:to_s)

      Array.wrap(collection.parameters).any? do |p|
        p = p.to_h.stringify_keys
        next false unless p['t'].to_s.include?('concept_ids')

        values = Array.wrap(p['v']).map(&:to_s)
        next values.intersect?(covering_ids) if p['m'].to_s == 'e' || p['t'].to_s.start_with?('not_')

        inclusion = DataCycleCore::Type::StoredFilter::Parameters::FILTER_PREFIX[p['m']].nil?
        inclusion && values.intersect?(tree_ids) && !values.intersect?(covering_ids)
      end
    end

    def log(message)
      @logger&.info("[LifeCycleSync] #{message}")
      puts "[LifeCycleSync] #{message}" if @verbose # rubocop:disable Rails/Output
    end
  end
end
