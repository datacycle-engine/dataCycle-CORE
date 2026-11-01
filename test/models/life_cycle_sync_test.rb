# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Behavior spec for LifeCycleSync: only "active" <=> "archive" stage transitions are performed,
  # other stages (e.g. drafts) and stage-less contents are never touched. The dummy app's life_cycle
  # feature (Inhaltspools: Vorschläge / Recherche / Aktuelle Inhalte / Archiv) configures no
  # active_name, and the default it falls back to ("Aktuell") is not one of its stages - so the tests
  # name the active stage, the way the rake task's active_name argument does. It configures no
  # sync venue_relation either, which leaves venues alone, so the tests name that one too.
  class LifeCycleSyncTest < ActiveSupport::TestCase
    TREE = 'Inhaltspools'
    ACTIVE = 'Aktuelle Inhalte'
    DRAFT = 'Vorschläge'
    RESEARCH = 'Recherche'
    ARCHIVE = 'Archiv'
    VENUE_RELATION = 'content_location'

    setup do
      @watch_list = DataCycleCore::TestPreparations.create_watch_list(name: "LifeCycleSync Test #{SecureRandom.hex(4)}")
    end

    test 'archives past events in the active stage' do
      event = create_event(name: 'past event', stage: ACTIVE, from: 10.days.ago.midday, to: 5.days.ago)

      stats = run_sync

      assert_equal [ARCHIVE], stage_names(event)
      assert_equal 1, stats[:archived]
    end

    test 'never archives past events in a draft stage' do
      event = create_event(name: 'past draft', stage: DRAFT, from: 10.days.ago.midday, to: 5.days.ago)

      stats = run_sync

      assert_equal [DRAFT], stage_names(event)
      assert_equal 0, stats[:archived]
    end

    test 'does not archive past events without a stage' do
      event = create_event(name: 'past stageless', stage: nil, from: 10.days.ago.midday, to: 5.days.ago)

      stats = run_sync

      assert_empty stage_names(event)
      assert_equal 0, stats[:archived]
    end

    test 'archives past events that ended before the materialised occurrence window' do
      event = create_event(name: 'long past event', stage: ACTIVE, from: 10.years.ago.midday, to: 10.years.ago.midday + 2.days)

      assert_outside_occurrence_window(event)

      stats = run_sync

      assert_equal [ARCHIVE], stage_names(event)
      assert_equal 1, stats[:archived]
    end

    test 'keeps events that start after the materialised occurrence window' do
      event = create_event(name: 'far future event', stage: ACTIVE, from: 10.years.from_now.midday, to: 10.years.from_now.midday + 2.days)

      assert_outside_occurrence_window(event)

      stats = run_sync

      assert_equal [ACTIVE], stage_names(event)
      assert_equal 0, stats[:archived]
    end

    test 'keeps future events in the active stage' do
      event = create_event(name: 'future event', stage: ACTIVE, from: 2.days.from_now.midday, to: 5.days.from_now)

      stats = run_sync

      assert_equal [ACTIVE], stage_names(event)
      assert_equal 0, stats[:archived]
    end

    test 'un-archives archived events with future dates back to the active stage' do
      event = create_event(name: 'returning event', stage: ARCHIVE, from: 2.days.from_now.midday, to: 5.days.from_now)

      stats = run_sync

      assert_equal [ACTIVE], stage_names(event)
      assert_equal 1, stats[:unarchived]
    end

    test 'restores the pre-archive stage from history on un-archive' do
      event = create_event(name: 'returning draft', stage: DRAFT, from: 2.days.from_now.midday, to: 5.days.from_now)
      set_stage(event, ARCHIVE) # manually archived; job-archived contents are always in the active stage before

      run_sync

      assert_equal [DRAFT], stage_names(event)
    end

    test 'counts a write the template rejects as an error' do
      event = create_event(name: 'returning event', stage: ACTIVE, from: 2.days.from_now.midday, to: 5.days.from_now)
      set_stage(event, ARCHIVE)
      # the pre-archive stage has left data_pool's concept scheme since, so the template rejects it
      history_id = DataCycleCore::Thing::History.where(thing_id: event.id).order(updated_at: :desc, created_at: :desc).pick(:id)
      other_concept_id = DataCycleCore::Concept.where.not(id: DataCycleCore::Concept.for_tree(TREE).select(:id)).pick(:id)
      DataCycleCore::ConceptContent::History.where(content_data_history_id: history_id, relation: 'data_pool').delete_all
      DataCycleCore::ConceptContent::History.create!(content_data_history_id: history_id, concept_id: other_concept_id, relation: 'data_pool')

      stats = run_sync

      assert_equal [ARCHIVE], stage_names(event)
      assert_equal 0, stats[:unarchived]
      assert_equal 1, stats[:errors]
    end

    test 'counts a content the life_cycle feature does not allow as an error, also in a dry run' do
      event = create_event(name: 'past event', stage: ACTIVE, from: 10.days.ago.midday, to: 5.days.ago)

      [true, false].each do |dry_run|
        stats = with_life_cycle_configuration('allowed' => false) { run_sync(dry_run:) }

        assert_equal 0, stats[:archived]
        assert_equal 1, stats[:errors]
      end
      assert_equal [ACTIVE], stage_names(event)
    end

    test 'archives active-stage venues once only archived contents link to them' do
      event = create_event(name: 'past event', stage: ACTIVE, from: 10.days.ago.midday, to: 5.days.ago)
      venue = create_venue(name: 'orphaned venue', stage: ACTIVE, linked_from: event)

      stats = run_sync

      assert_equal [ARCHIVE], stage_names(event)
      assert_equal [ARCHIVE], stage_names(venue)
      assert_equal 1, stats[:venues_archived]
    end

    test 'keeps venues linked by non-archived contents' do
      past_event = create_event(name: 'past event', stage: ACTIVE, from: 10.days.ago.midday, to: 5.days.ago)
      future_event = create_event(name: 'future event', stage: ACTIVE, from: 2.days.from_now.midday, to: 5.days.from_now)
      venue = create_venue(name: 'shared venue', stage: ACTIVE, linked_from: past_event)
      link_venue(future_event, venue)

      stats = run_sync

      assert_equal [ACTIVE], stage_names(venue)
      assert_equal 0, stats[:venues_archived]
    end

    test 'never archives draft-stage venues' do
      event = create_event(name: 'past event', stage: ACTIVE, from: 10.days.ago.midday, to: 5.days.ago)
      venue = create_venue(name: 'draft venue', stage: DRAFT, linked_from: event)

      stats = run_sync

      assert_equal [ARCHIVE], stage_names(event)
      assert_equal [DRAFT], stage_names(venue)
      assert_equal 0, stats[:venues_archived]
    end

    test 'un-archives venues relinked by non-archived contents' do
      event = create_event(name: 'future event', stage: ACTIVE, from: 2.days.from_now.midday, to: 5.days.from_now)
      venue = create_venue(name: 'returning venue', stage: ARCHIVE, linked_from: event)

      stats = run_sync

      assert_equal [ACTIVE], stage_names(venue)
      assert_equal 1, stats[:venues_unarchived]
    end

    test 'archives venues whose remaining links are their own' do
      event = create_event(name: 'past event', stage: ACTIVE, from: 10.days.ago.midday, to: 5.days.ago)
      venue = create_venue(name: 'slope venue', stage: ACTIVE, linked_from: event, template_name: 'Piste')
      snow_resort = DataCycleCore::TestPreparations.create_content(template_name: 'Skigebiet', data_hash: { name: 'held by the venue' })
      venue.set_data_hash(data_hash: { snow_resort: [snow_resort.id] }, partial_update: true, prevent_history: true)

      stats = run_sync

      assert_equal [ARCHIVE], stage_names(venue)
      assert_equal 1, stats[:venues_archived]
    end

    test 'leaves venues alone without a venue relation' do
      event = create_event(name: 'past event', stage: ACTIVE, from: 10.days.ago.midday, to: 5.days.ago)
      venue = create_venue(name: 'orphaned venue', stage: ACTIVE, linked_from: event)

      stats = run_sync(venue_relation: nil)

      assert_equal [ARCHIVE], stage_names(event)
      assert_equal [ACTIVE], stage_names(venue)
      assert_equal 0, stats[:venues_archived]
    end

    test 'takes the venue relation from the life_cycle feature configuration' do
      event = create_event(name: 'past event', stage: ACTIVE, from: 10.days.ago.midday, to: 5.days.ago)
      venue = create_venue(name: 'orphaned venue', stage: ACTIVE, linked_from: event)

      stats = with_life_cycle_configuration('sync' => { 'venue_relation' => VENUE_RELATION }) do
        run_sync(venue_relation: nil)
      end

      assert_equal [ARCHIVE], stage_names(venue)
      assert_equal 1, stats[:venues_archived]
    end

    test 'dry run counts venues relinked by would-be un-archived contents' do
      event = create_event(name: 'returning event', stage: ARCHIVE, from: 2.days.from_now.midday, to: 5.days.from_now)
      venue = create_venue(name: 'returning venue', stage: ARCHIVE, linked_from: event)

      stats = run_sync(dry_run: true)

      assert_equal [ARCHIVE], stage_names(venue)
      assert_equal 1, stats[:unarchived]
      assert_equal 1, stats[:venues_unarchived]
    end

    test 'dry run counts candidates including simulated venue changes but writes nothing' do
      event = create_event(name: 'past event', stage: ACTIVE, from: 10.days.ago.midday, to: 5.days.ago)
      venue = create_venue(name: 'orphaned venue', stage: ACTIVE, linked_from: event)

      stats = run_sync(dry_run: true)

      assert_equal [ACTIVE], stage_names(event)
      assert_equal [ACTIVE], stage_names(venue)
      assert_equal 1, stats[:archived]
      # the venue phase simulates the would-be event archiving, so the count matches a real run
      assert_equal 1, stats[:venues_archived]
    end

    test 'takes the active stage from the life_cycle feature configuration' do
      event = create_event(name: 'past research', stage: RESEARCH, from: 10.days.ago.midday, to: 5.days.ago)

      with_life_cycle_configuration('active_name' => RESEARCH) do
        DataCycleCore::LifeCycleSync.new(endpoint_id_or_slug: @watch_list.id).call
      end

      assert_equal [ARCHIVE], stage_names(event)
    end

    test 'raises when the scope stored filter excludes a stage' do
      filter = create_scope_filter({ 'c' => 'a', 't' => 'concept_ids', 'm' => 'e', 'n' => TREE, 'v' => [stage_id(ARCHIVE)] })

      error = assert_raises(RuntimeError) { DataCycleCore::LifeCycleSync.new(endpoint_id_or_slug: filter.id, active_name: ACTIVE).call }

      assert_match(/excludes '#{ARCHIVE}'/o, error.message)
    end

    test 'raises when the scope stored filter includes the other stages only' do
      filter = create_scope_filter({ 'c' => 'a', 't' => 'concept_ids', 'm' => 'i', 'n' => TREE, 'v' => [stage_id(ACTIVE)] })

      error = assert_raises(RuntimeError) { DataCycleCore::LifeCycleSync.new(endpoint_id_or_slug: filter.id, active_name: ACTIVE).call }

      assert_match(/excludes '#{ARCHIVE}'/o, error.message)
    end

    test 'raises when the scope stored filter includes the other stages only, without a mode' do
      filter = create_scope_filter({ 'c' => 'a', 't' => 'concept_ids', 'n' => TREE, 'v' => [stage_id(ACTIVE)] })

      error = assert_raises(RuntimeError) { DataCycleCore::LifeCycleSync.new(endpoint_id_or_slug: filter.id, active_name: ACTIVE).call }

      assert_match(/excludes '#{ARCHIVE}'/o, error.message)
    end

    test 'accepts a scope stored filter on another concept scheme' do
      other_concept_id = DataCycleCore::Concept.where.not(id: DataCycleCore::Concept.for_tree(TREE).select(:id)).pick(:id)
      filter = create_scope_filter({ 'c' => 'a', 't' => 'concept_ids', 'm' => 'i', 'n' => 'Inhaltstypen', 'v' => [other_concept_id] })

      stats = DataCycleCore::LifeCycleSync.new(endpoint_id_or_slug: filter.id, active_name: ACTIVE, dry_run: true).call

      assert_equal 0, stats[:errors]
    end

    private

    def create_scope_filter(parameter)
      DataCycleCore::StoredFilter.create!(
        name: "LifeCycleSync guard #{SecureRandom.hex(4)}",
        user: DataCycleCore::User.find_by(email: 'admin@datacycle.at'),
        parameters: [parameter]
      )
    end

    def run_sync(active_name: ACTIVE, venue_relation: VENUE_RELATION, **)
      DataCycleCore::LifeCycleSync.new(endpoint_id_or_slug: @watch_list.id, active_name:, venue_relation:, **).call
    end

    # merged into each content's own configuration, since the stage writes read the life_cycle
    # feature's `allowed` from the template's data_pool property
    def with_life_cycle_configuration(overrides, &)
      configuration = DataCycleCore::Feature::LifeCycle.method(:configuration)

      DataCycleCore::Feature::LifeCycle.stub(:configuration, ->(*args) { configuration.call(*args).merge(overrides) }, &)
    end

    # data_pool internal_names of the thing, freshly loaded
    def stage_names(thing)
      DataCycleCore::Thing.find(thing.id).data_pool&.pluck(:name) || []
    end

    def stage_id(name)
      DataCycleCore::Concept.id_for_tree_with_name(TREE, name)
    end

    # stage: nil leaves the event without a data_pool stage
    def create_event(name:, stage:, from:, to:)
      schedule = DataCycleCore::TestPreparations.generate_schedule(from, to, 1.hour).serialize_schedule_object

      event = DataCycleCore::TestPreparations.create_content(
        template_name: 'Event',
        data_hash: { name:, event_schedule: [schedule.schedule_object.to_hash] }
      )
      set_stage(event, stage)
      @watch_list.things << event

      event
    end

    def create_venue(name:, stage:, linked_from: nil, template_name: 'POI')
      venue = DataCycleCore::TestPreparations.create_content(template_name:, data_hash: { name: })
      set_stage(venue, stage)
      link_venue(linked_from, venue) if linked_from

      venue
    end

    # Occurrences are materialised only within DataCycleCore.schedule_occurrences_range, so a schedule
    # outside it has none - the case the window tests are about, which they would otherwise not test.
    def assert_outside_occurrence_window(thing)
      assert_nil DataCycleCore::Schedule.where(thing_id: thing.id, relation: 'event_schedule').pick(:occurrences)
    end

    def link_venue(event, venue)
      event.set_data_hash(data_hash: { content_location: [venue.id] }, partial_update: true, prevent_history: true)
    end

    # prevent_history: false so the pre-archive stage is restorable from history (like real edits)
    def set_stage(thing, stage)
      thing.set_data_hash(
        data_hash: { data_pool: stage.nil? ? [] : [stage_id(stage)] },
        partial_update: true,
        prevent_history: false
      )
    end
  end
end
