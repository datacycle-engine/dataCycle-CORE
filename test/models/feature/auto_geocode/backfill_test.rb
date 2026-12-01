# frozen_string_literal: true

require 'test_helper'
require 'helpers/auto_geocode_test_helper'

module DataCycleCore
  class AutoGeocodeBackfillTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include DataCycleCore::AutoGeocodeTestHelper

    test 'backfill enqueues only the contents that need geocoding and counts the rest by reason' do
      needed = create_content(GEOCODE_TEMPLATE, { name: 'Backfill Needed', address: ADDRESS })
      imprecise = create_content(GEOCODE_TEMPLATE, { name: 'Backfill Imprecise', address: ADDRESS_WITHOUT_HOUSE_NUMBER })
      done = create_content(GEOCODE_TEMPLATE, { name: 'Backfill Done', address: ADDRESS, location: sample_point })
      contents = DataCycleCore::Thing.where(id: [needed.id, imprecise.id, done.id])

      stats = nil
      enqueued = capture_perform_later do
        stats = DataCycleCore::Feature::AutoGeocode.backfill(contents)
      end

      assert_equal [[needed.id]], enqueued
      assert_equal 1, stats[:needed]
      assert_equal 1, stats[:insufficient_address]
      assert_equal 1, stats[:has_coordinates]
      assert_equal 0, stats[:errors]
      assert_includes DataCycleCore::Feature::AutoGeocode.backfill_summary(stats), '3 contents checked'
    end

    test 'backfill leaves the contents of an excluded external source to it and counts them apart' do
      excluded = imported_content('Backfill Excluded Source', 'remote-system')
      needed = create_content(GEOCODE_TEMPLATE, { name: 'Backfill Beside Excluded Source', address: ADDRESS })

      stats = nil
      enqueued = with_excluded_external_sources(['remote-system']) do
        capture_perform_later do
          stats = DataCycleCore::Feature::AutoGeocode.backfill(DataCycleCore::Thing.where(id: [excluded.id, needed.id]))
        end
      end
      summary = DataCycleCore::Feature::AutoGeocode.backfill_summary(stats)

      assert_equal [[needed.id]], enqueued
      assert_equal 1, stats[:excluded_external_source]
      assert_includes summary, '2 contents checked: 1 enqueued'
      assert_includes summary, '1 from an excluded external source'
    end

    test 'backfill does not re-enqueue content it already geocoded, but the hook still refreshes it' do
      create_geocoded_concept
      content = create_content(GEOCODE_TEMPLATE, { name: 'Backfill Already Geocoded', address: ADDRESS })
      stub_geocode_address(sample_point) { content.auto_geocode! }
      content.reload

      assert_equal :refreshable, content.auto_geocode_status
      assert content.queue_geocoding?(['address']), 'an address change must still refresh coordinates we own'

      stats = nil
      enqueued = capture_perform_later do
        stats = DataCycleCore::Feature::AutoGeocode.backfill(DataCycleCore::Thing.where(id: content.id))
      end

      assert_empty enqueued, 'the backfill fills gaps; it must not re-geocode what it already geocoded'
      assert_equal 1, stats[:refreshable]
    end

    test 'backfill with revalidate also enqueues content it geocoded itself' do
      create_geocoded_concept
      content = auto_geocoded_content('Backfill Revalidate')

      stats = nil
      enqueued = capture_perform_later do
        stats = DataCycleCore::Feature::AutoGeocode.backfill(DataCycleCore::Thing.where(id: content.id), revalidate: true)
      end

      assert_equal [[content.id]], enqueued, 'a re-validation re-checks the coordinates this feature set'
      assert_equal 1, stats[:refreshable]
      assert_equal 1, stats[:selected]
      assert_includes DataCycleCore::Feature::AutoGeocode.backfill_summary(stats), '1 contents checked: 1 enqueued'
      assert_includes DataCycleCore::Feature::AutoGeocode.backfill_summary(stats, dry_run: true), '1 would be enqueued'
    end

    test 'backfill with revalidate also enqueues auto-geocoded coordinates from an address that no longer yields a position' do
      create_geocoded_concept
      content = create_content(GEOCODE_TEMPLATE, { name: 'Backfill Centroid', address: ADDRESS_WITHOUT_HOUSE_NUMBER, location: sample_point })
      own_content(content)
      contents = DataCycleCore::Thing.where(id: content.id)

      assert_empty(capture_perform_later { DataCycleCore::Feature::AutoGeocode.backfill(contents) }, 'filling gaps leaves existing coordinates alone')

      stats = nil
      enqueued = capture_perform_later do
        stats = DataCycleCore::Feature::AutoGeocode.backfill(contents, revalidate: true)
      end

      assert_equal [[content.id]], enqueued
      assert_includes DataCycleCore::Feature::AutoGeocode.backfill_summary(stats), '1 auto-geocoded from an imprecise address'
    end

    test 'backfill re-raises a database error instead of swallowing it' do
      content = create_content(GEOCODE_TEMPLATE, { name: 'Backfill DB Error', address: ADDRESS })

      # A failed statement leaves a surrounding transaction unusable (the backfill also runs from a
      # data migration), so counting it as one content's error would make every later query fail with
      # PG::InFailedSqlTransaction and hide the real cause.
      stub_perform_later_raising(ActiveRecord::StatementInvalid.new('PG::UndefinedTable')) do
        assert_raises ActiveRecord::StatementInvalid do
          DataCycleCore::Feature::AutoGeocode.backfill(DataCycleCore::Thing.where(id: content.id))
        end
      end
    end

    test 'backfill counts a non-database error per content and logs it, keeping the batch going' do
      content = create_content(GEOCODE_TEMPLATE, { name: 'Backfill Soft Error', address: ADDRESS })
      log = []
      logger = Object.new
      logger.define_singleton_method(:error) { |message| log << message }

      stats = stub_perform_later_raising(RuntimeError.new('boom')) do
        DataCycleCore::Feature::AutoGeocode.backfill(DataCycleCore::Thing.where(id: content.id), logger:)
      end

      assert_equal 1, stats[:errors]
      assert_equal 1, log.size
      assert_includes log.first, content.id
      assert_includes log.first, 'boom'
    end

    test 'backfill in dry_run mode counts without enqueuing' do
      content = create_content(GEOCODE_TEMPLATE, { name: 'Backfill Dry', address: ADDRESS })
      contents = DataCycleCore::Thing.where(id: content.id)

      stats = nil
      enqueued = capture_perform_later do
        stats = DataCycleCore::Feature::AutoGeocode.backfill(contents, dry_run: true)
      end

      assert_empty enqueued
      assert_equal 1, stats[:needed]
      assert_includes DataCycleCore::Feature::AutoGeocode.backfill_summary(stats, dry_run: true), 'would be enqueued'
    end

    test 'backfill counts the enqueues the queue accepted, not the duplicates it dropped' do
      content = create_content(GEOCODE_TEMPLATE, { name: 'Backfill Duplicate', address: ADDRESS })

      # AutoGeocodeThingJob is a UniqueApplicationJob: for a content that already has a duplicate
      # waiting, abort_if_queued throws :abort and perform_later answers false instead of a job
      stats = stub_perform_later_returning(false) do
        DataCycleCore::Feature::AutoGeocode.backfill(DataCycleCore::Thing.where(id: content.id))
      end
      summary = DataCycleCore::Feature::AutoGeocode.backfill_summary(stats)

      assert_equal 1, stats[:needed]
      assert_equal 0, stats[:enqueued]
      assert_includes summary, '1 contents checked'
      assert_includes summary, '0 enqueued'
      assert_includes summary, '1 already had a job queued'
    end

    private

    # makes AutoGeocodeThingJob.perform_later answer a fixed value, to exercise the backfill against
    # an enqueue that was aborted (false) without building the queue rows that abort it
    def stub_perform_later_returning(value)
      job = DataCycleCore::AutoGeocodeThingJob
      original = job.method(:perform_later)
      job.define_singleton_method(:perform_later) { |*_args| value }
      yield
    ensure
      job.define_singleton_method(:perform_later, original)
    end

    # makes AutoGeocodeThingJob.perform_later raise, to exercise the backfill's error handling
    def stub_perform_later_raising(error)
      job = DataCycleCore::AutoGeocodeThingJob
      original = job.method(:perform_later)
      job.define_singleton_method(:perform_later) { |*_args| raise error }
      yield
    ensure
      job.define_singleton_method(:perform_later, original)
    end
  end
end
