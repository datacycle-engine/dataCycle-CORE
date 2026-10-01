# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class SyncApiSerializeTest < ActiveSupport::TestCase
    include ActiveJob::TestHelper
    include DataCycleCore::ActiveStorageHelper

    def create_event
      DataCycleCore::TestPreparations.create_content(template_name: 'Event', data_hash: { name: 'Test Event' })
    end

    def update_event(event, data_hash)
      event.set_data_hash(data_hash:, partial_update: true, prevent_history: true)
      event
    end

    def create_event_with_overlay
      item = create_event
      update_event(item, {
        description: 'Test description',
        overlay: [{ name: 'Test Overlay' }]
      })
    end

    def create_event_with_classifications
      item = create_event
      update_event(item, { event_status: [DataCycleCore::Concept.find_by(name: 'Veranstaltung geplant').id] })
    end

    def create_event_with_mapped_classification
      item = create_event
      update_event(item, { event_status: [DataCycleCore::Concept.find_by(name: 'Test Veranstaltung geplant').id] })
    end

    def create_event_with_overlay_mapped_classifications
      item = create_event
      update_event(item, {
        event_status: [DataCycleCore::Concept.find_by(name: 'Test Veranstaltung geplant').id],
        overlay: [{ name: 'Test Overlay', event_status: [DataCycleCore::Concept.find_by(name: 'Test Veranstaltung abgesagt').id] }]
      })
    end

    def create_event_with_overlay_classifications
      item = create_event
      update_event(item, {
        event_status: [DataCycleCore::Concept.find_by(name: 'Veranstaltung geplant').id],
        overlay: [{ name: 'Test Overlay', event_status: [DataCycleCore::Concept.find_by(name: 'Veranstaltung abgesagt').id] }]
      })
    end

    def event_date_range(month)
      { start_date: Time.new(2020, month, 1).in_time_zone, end_date: Time.new(2020, month, 20).in_time_zone }
    end

    def create_event_with_schedule
      item = create_event
      update_event(item, { schedule: [{ event_date: event_date_range(1) }] })
    end

    def create_event_with_overlay_schedule
      item = create_event
      update_event(item, {
        schedule: [{ event_date: event_date_range(1) }],
        overlay: [{ schedule: [{ event_date: event_date_range(2) }] }]
      })
    end

    def create_image_with_asset
      DataCycleCore::TestPreparations.create_content(template_name: 'Bild', data_hash: { name: 'Test Bild', asset: upload_image('test_rgb.jpeg').id })
    end

    def create_event_with_image(image, overlay_image)
      item = create_event
      data_hash = {
        image: [image]
      }
      data_hash[:overlay] = [{ image: [overlay_image].compact }.compact].compact if overlay_image.present?
      update_event(item, data_hash)
    end

    def create_schedule(dtstart, dtend, duration)
      schedule = DataCycleCore::Schedule.new
      dtstart = Time.parse(dtstart).in_time_zone
      dtend = Time.parse(dtend).in_time_zone
      end_time = dtstart + duration
      schedule.schedule_object = IceCube::Schedule.new(dtstart, end_time:) do |s|
        s.add_recurrence_rule(IceCube::Rule.daily.hour_of_day(9).until(dtend))
      end
      schedule.schedule_object.to_hash.merge(dtstart:, dtend:).compact
    end

    def create_event_with_event_schedule(schedule_hash, overlay_schedule_hash)
      item = create_event
      data_hash = {
        event_schedule: Array.wrap(schedule_hash)
      }
      data_hash[:overlay] = [{ event_schedule: Array.wrap(overlay_schedule_hash).compact }.compact].compact if overlay_schedule_hash.present?
      update_event(item, data_hash)
    end

    test 'event with schedule' do
      event = create_event_with_schedule
      serialized_event = event.to_sync_data

      assert_equal(['de', 'included', 'classifications'].sort, serialized_event.keys.sort)
      main_data = serialized_event['de']

      ['id', 'name', 'schedule', 'template_name', 'updated_at', 'created_at'].each do |attribute|
        assert_predicate(main_data[attribute], :present?)
      end
      schedule_data = serialized_event.dig('de', 'schedule', 0, 'de')

      ['id', 'event_date', 'template_name', 'updated_at', 'created_at'].each do |attribute|
        assert_predicate(schedule_data[attribute], :present?)
      end
    end

    test 'event with overlay' do
      event = create_event_with_overlay
      serialized_event = event.to_sync_data

      assert_equal(['de', 'included', 'classifications'].sort, serialized_event.keys.sort)
      main_data = serialized_event['de']

      ['id', 'name', 'description', 'template_name', 'updated_at', 'created_at'].each do |attribute|
        assert_predicate(main_data[attribute], :present?)
      end
      assert_equal(event.name_overlay, main_data['name'])
      assert_equal(event.description_overlay, main_data['description'])
    end

    test 'event_with_overlay_schedule' do
      event = create_event_with_overlay_schedule
      serialized_event = event.to_sync_data

      assert_equal(['de', 'included', 'classifications'].sort, serialized_event.keys.sort)
      main_data = serialized_event['de']

      ['id', 'name', 'schedule', 'template_name', 'updated_at', 'created_at'].each do |attribute|
        assert_predicate(main_data[attribute], :present?)
      end
      assert_nil(main_data['event_date'])
    end

    test 'event_with_event_schedule' do
      dtfrom = '2019-11-20T09:00:00'
      dtend = '2020-01-04T16:00:00'
      schedule_hash = create_schedule(dtfrom, dtend, 7.hours)
      odtfrom = '2020-11-20T09:00:00.000+01:00'
      odtend = '2021-01-04T16:00:00.000+01:00'
      overlay_schedule_hash = create_schedule(odtfrom, odtend, 7.hours)
      event = create_event_with_event_schedule(schedule_hash, overlay_schedule_hash)

      serialized_event = event.to_sync_data

      assert_equal(['de', 'included', 'classifications'].sort, serialized_event.keys.sort)
      main_data = serialized_event['de']

      ['id', 'name', 'end_date', 'start_date', 'event_schedule', 'template_name', 'updated_at', 'created_at'].each do |attribute|
        assert_predicate(main_data[attribute], :present?)
      end

      assert_equal(odtfrom, main_data['start_date'])
      assert_equal(odtend, main_data['end_date'])
      assert_equal(odtfrom.in_time_zone, main_data.dig('event_schedule', 0, 'dtstart').in_time_zone)
      assert_equal(odtend.in_time_zone, main_data.dig('event_schedule', 0, 'dtend').in_time_zone)

      serialized_schedule = main_data.dig('event_schedule', 0)

      assert_not(serialized_schedule.key?('thing_id') || serialized_schedule.key?(:thing_id))
      assert_not(serialized_schedule.key?('relation') || serialized_schedule.key?(:relation))
    end

    test 'event with linked image' do
      image = DataCycleCore::TestPreparations.create_content(template_name: 'Bild', data_hash: { name: 'Test Bild' })
      overlay_image = DataCycleCore::DummyDataHelper.create_data('image')
      event = create_event_with_image(image.id, overlay_image.id)

      serialized_event = event.to_sync_data

      assert_equal(['de', 'included', 'classifications'].sort, serialized_event.keys.sort)
      main_data = serialized_event['de']

      ['id', 'name', 'image', 'template_name', 'updated_at', 'created_at'].each do |attribute|
        assert_predicate(main_data[attribute], :present?)
      end
      assert_equal(overlay_image.id, main_data.dig('image', 0))

      assert_equal(1, serialized_event['included'].size)
      included_image = serialized_event['included'].first

      assert_equal(['image'], included_image['attribute_name'])
      assert_nil(included_image['included'])

      included_image_data = included_image['de']

      assert_equal(overlay_image.id, included_image_data['id'])
      ['id', 'name', 'upload_date', 'template_name', 'updated_at', 'created_at'].each do |attribute|
        assert_predicate(included_image_data[attribute], :present?)
      end
    end

    test 'test classifications,set only in event' do
      event = create_event_with_classifications
      serialized_event = event.to_sync_data

      assert_equal(['de', 'included', 'classifications'].sort, serialized_event.keys.sort)

      assert_equal(event.event_status, event.event_status_overlay)
      serialized_classification = serialized_event['classifications'].detect { |i| i['attribute_name']&.include?('event_status') }

      assert_equal(event.event_status_overlay.first.name, serialized_classification['name'])
    end

    test 'test classifications, set differently in event and overlay' do
      event = create_event_with_overlay_classifications
      serialized_event = event.to_sync_data

      assert_equal('Veranstaltung geplant', event.event_status.first.name)
      assert_equal('Veranstaltung abgesagt', event.event_status_overlay.first.name)

      serialized_classification = serialized_event['classifications'].detect { |i| i['attribute_name'].include?('event_status') }

      assert_equal(event.event_status_overlay.first.name, serialized_classification['name'])
    end

    test 'serialize mapped classifications' do
      event = create_event_with_mapped_classification
      serialized_event = event.to_sync_data

      assert_equal('Veranstaltung', event.data_type.first.name)

      # original Event
      assert_equal(3, event.concepts.size)
      assert_equal(1, event.data_type.size)
      assert_equal(1, event.event_status.size)
      assert_equal(['Test Veranstaltung geplant'], event.event_status.pluck(:name).sort)

      # serialized_event
      assert_equal(1, serialized_event.dig('de', 'universal_classifications').size)
      assert_equal(['Test1'], DataCycleCore::Concept.where(id: serialized_event.dig('de', 'universal_classifications')).pluck(:name))

      # serialized_event classifications
      assert_equal(4, serialized_event['classifications'].size)
      assert_equal(1, serialized_event['classifications'].count { |i| i['attribute_name'].include?('event_status') })
      assert_equal(1, serialized_event['classifications'].count { |i| i['attribute_name'].include?('universal_classifications') })
      assert_equal(['Test Veranstaltung geplant'], serialized_event['classifications'].select { |i| i['attribute_name'].include?('event_status') }.pluck('name').sort)
      assert_equal(['Test1'], serialized_event['classifications'].select { |i| i['attribute_name'].include?('universal_classifications') }.pluck('name').sort)
    end

    # The three tests below pin the order of every concept list that reaches a sync payload, for the
    # reason Content::ContentLoader#load_classifications gives: a reordered list is a changed value to
    # the consuming instance, which then re-imports a content that did not change.
    test 'universal_classifications is serialized in id order, mapped ids included' do
      # Concept ids are random UUIDs, so the concepts are picked by their order and the mapping is made
      # here: the mapped id the tap appends always sorts into the middle rather than onto the end, and
      # no concept the fixtures map onto (Test Veranstaltung abgesagt, from Test2) adds one of its own.
      status = DataCycleCore::Concept.find_by(name: 'Veranstaltung geplant')
      first, mapped, *rest = DataCycleCore::Concept
        .where.not(id: DataCycleCore::ConceptLink.related.select(:child_id))
        .where.not(id: status.id)
        .reorder(:id)
        .first(4)
      DataCycleCore::ConceptLink.create!(parent: mapped, child: status, link_type: DataCycleCore::ConceptLink::LINK_TYPE_RELATED)

      event = update_event(create_event, { event_status: [status.id], universal_classifications: [first, *rest].pluck(:id).reverse })
      serialized = event.to_sync_data.dig('de', 'universal_classifications')

      assert_equal([first, mapped, *rest].pluck(:id), serialized)
    end

    test 'a preloaded concept list reads back in the order a queried one does' do
      ids = DataCycleCore::Concept.reorder(:id).limit(3).pluck(:id)
      event = update_event(create_event, { universal_classifications: ids.reverse })
      queried = DataCycleCore::Thing.find(event.id).universal_classifications.pluck(:id)

      preloaded_event = DataCycleCore::Thing.where(id: event.id).preload(concept_contents: :concept).first
      # Concept.default_scope's ORDER BY never runs on the preloaded branch, so hand the loaded rows
      # over in the reverse order to stand in for the order Postgres is free to return once anything
      # writes to concept_contents
      reversed = queried.reverse
      preloaded_event.association(:concept_contents).target.sort_by! { |cc| reversed.index(cc.concept_id) || -1 }

      assert_equal(queried, preloaded_event.universal_classifications.pluck(:id))
    end

    test 'the sync preload hands its concepts back in id order' do
      ids = DataCycleCore::Concept.reorder(:id).limit(3).pluck(:id)
      event = update_event(create_event, { universal_classifications: ids.reverse })

      _things, preloaded = DataCycleCore::Thing.where(id: event.id).preload_sync_data

      assert_equal(preloaded['classifications'].keys.sort, preloaded['classifications'].keys)
    end

    test 'the sync preload of ids that no longer load a content returns empty lists' do
      relation = DataCycleCore::Thing.where(id: create_event.id)

      # The ids come from the relation, the contents from a second query, so a content deleted
      # in between leaves ids without contents.
      things, preloaded = DataCycleCore::Thing.stub(:default_scoped, DataCycleCore::Thing.none) { relation.preload_sync_data }

      assert_empty(things)
      assert_empty(preloaded['contents'])
      assert_empty(preloaded['concept_contents'])
      assert_empty(preloaded['full_classifications'])
    end

    def create_event_new_overlay
      DataCycleCore::TestPreparations.create_content(template_name: 'EventNewOverlay', data_hash: { name: 'Test Event' })
    end

    test 'EventNewOverlay name_override is serialized as name' do
      event = create_event_new_overlay
      update_event(event, { name_override: 'Overridden Name' })

      serialized_event = event.to_sync_data

      assert_equal(['de', 'included', 'classifications'].sort, serialized_event.keys.sort)
      main_data = serialized_event['de']

      ['id', 'name', 'template_name', 'updated_at', 'created_at'].each do |attribute|
        assert_predicate(main_data[attribute], :present?)
      end

      assert_equal('Overridden Name', event.name_overlay)
      assert_equal('Overridden Name', main_data['name'])
    end

    test 'EventNewOverlay image_override is serialized as image' do
      image = DataCycleCore::TestPreparations.create_content(template_name: 'Bild', data_hash: { name: 'Original Image' })
      override_image = DataCycleCore::DummyDataHelper.create_data('image')

      event = create_event_new_overlay
      update_event(event, { image: [image.id], image_override: [override_image.id] })

      serialized_event = event.to_sync_data

      assert_equal(['de', 'included', 'classifications'].sort, serialized_event.keys.sort)
      main_data = serialized_event['de']

      ['id', 'name', 'image', 'template_name', 'updated_at', 'created_at'].each do |attribute|
        assert_predicate(main_data[attribute], :present?)
      end

      assert_equal([override_image.id], event.image_overlay.pluck(:id))
      assert_equal(override_image.id, main_data.dig('image', 0))

      included_image = serialized_event['included'].detect { |i| i.dig('de', 'id') == override_image.id }

      assert_not_nil(included_image)
      assert_equal(['image'], included_image['attribute_name'])
    end

    test 'EventNewOverlay name_override and image_override together are serialized as name and image' do
      image = DataCycleCore::TestPreparations.create_content(template_name: 'Bild', data_hash: { name: 'Original Image' })
      override_image = DataCycleCore::DummyDataHelper.create_data('image')

      event = create_event_new_overlay
      update_event(event, {
        image: [image.id],
        name_override: 'Overridden Name',
        image_override: [override_image.id]
      })

      serialized_event = event.to_sync_data
      main_data = serialized_event['de']

      assert_equal('Overridden Name', main_data['name'])
      assert_equal(override_image.id, main_data.dig('image', 0))
    end

    test 'serialize mapped classifications overwritten in overlay' do
      # classifications can't be overwritten in overlay
      event = create_event_with_overlay_mapped_classifications
      serialized_event = event.to_sync_data

      assert_equal('Veranstaltung', event.data_type.first.name)

      assert_equal(1, serialized_event.dig('de', 'universal_classifications').size)
      assert_equal(['Test1'], DataCycleCore::Concept.where(id: serialized_event.dig('de', 'universal_classifications')).pluck(:name))

      assert_equal(5, serialized_event['classifications'].size)
      assert_equal(1, serialized_event['classifications'].count { |i| i['attribute_name'].include?('event_status') })
      assert_equal(2, serialized_event['classifications'].count { |i| i['attribute_name'].include?('universal_classifications') })
      assert_equal(['Test Veranstaltung abgesagt'], serialized_event['classifications'].select { |i| i['attribute_name'].include?('event_status') }.pluck('name').sort)
      assert_equal(['Test1', 'Test2'], serialized_event['classifications'].select { |i| i['attribute_name'].include?('universal_classifications') }.pluck('name').sort)
    end

    # The canonical description of #50337, which `SyncApi#unserializable_sync_property_names` and
    # `ImportFunctions#drop_blank_assets` both point at. `to_sync_h` used to build its hash with
    # `index_with` over every property name, so an ImageObject that could not serialize its asset
    # still emitted the key: `"asset": null`. On the receiving instance that null reached
    # `set_data_hash`, and `set_asset_id(nil, 'asset', 'image')` destroyed the AssetContent and,
    # through its `dependent: :destroy`, the local Asset with its ActiveStorage blob and file, while
    # `content_url` kept pointing at the file that had just been deleted.
    #
    # A partner instance exports the same content back, so a DcSync payload of an image reaches the
    # instance that owns the file. The round trip below feeds the payload straight into
    # `set_data_hash` — deliberately without `drop_blank_assets`, which guards the same hole for
    # payloads arriving from an instance that still runs the old serializer — so what it covers is
    # the serializer alone.
    test 'sync payload of an image omits its asset instead of nulling it' do
      main_data = create_image_with_asset.to_sync_data['de']

      assert_not(main_data.key?('asset'))
      assert_predicate(main_data['content_url'], :present?)
    end

    # Each of these names a value of the sending instance's own bookkeeping that the receiving one
    # cannot use - see `Content::Content#non_payload_property_names`.
    test 'sync payload omits the non-payload properties' do
      article = DataCycleCore::TestPreparations.create_content(
        template_name: 'Artikel',
        data_hash: { name: 'Sync Mongo Artikel', dc_mongo_key: 'doc-1', dc_mongo_collection: 'things', dc_ext_key_priority: 3, dummy: 'do_not_show' }
      )

      assert_equal('doc-1', article.dc_mongo_key)
      assert_equal(3, article.dc_ext_key_priority)
      # named rather than read off #non_payload_property_names, which would make the assertion
      # follow whatever that list happens to hold
      assert_empty(article.to_sync_data['de'].keys & ['dc_mongo_key', 'dc_mongo_collection', 'dc_ext_key_priority', 'dummy'])
    end

    test 'importing a sync payload keeps the local asset of an image' do
      image = create_image_with_asset
      asset_id = image.asset.id
      payload = image.to_sync_data['de'].slice(*image.importable_property_names)

      assert_no_difference -> { DataCycleCore::Image.count } do
        image.set_data_hash(data_hash: payload, prevent_history: true)
      end

      image.reload

      assert_equal(asset_id, image.asset&.id)
      assert_predicate(DataCycleCore::Image.find_by(id: asset_id)&.file, :attached?)
      assert_includes(image.content_url, image.id)
    end
  end
end
