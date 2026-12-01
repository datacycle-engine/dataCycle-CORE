# frozen_string_literal: true

require 'test_helper'
require 'helpers/auto_geocode_test_helper'

module DataCycleCore
  class AutoGeocodeOwnershipTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include DataCycleCore::AutoGeocodeTestHelper

    # --- writes that take the coordinates over, in the same write (pre-save) ---------------

    test 'clearing auto-geocoded coordinates ends the ownership in the same write' do
      create_geocoded_concept
      content = auto_geocoded_content('Cleared')

      content.set_data_hash(data_hash: { 'location' => nil }, prevent_history: true)

      assert_includes content.previous_datahash_changes.keys, 'location', 'a second save reports only its own changes'
      assert_nil content.reload.location
      assert_not content.auto_geocoded?
    end

    test 'an editor who moves auto-geocoded coordinates takes them over, in the same write' do
      create_geocoded_concept
      content = auto_geocoded_content('Editor Moves')

      editor_save(content, 'location' => other_point)

      assert_includes content.previous_datahash_changes.keys, 'location'
      content.reload

      assert_in_delta other_point.y, content.latitude.to_f, 0.0001
      assert_not content.auto_geocoded?
      assert_equal :has_coordinates, content.auto_geocode_status, 'neither an address change nor a re-validation may move the pin back'
    end

    test 'an editor save that leaves the pin where it is keeps the ownership' do
      create_geocoded_concept
      content = auto_geocoded_content('Editor Renames')

      editor_save(content, 'name' => 'Editor Renamed', 'location' => sample_point)

      assert_predicate content.reload, :auto_geocoded?
    end

    test 'an editor save that re-submits the pin as WKT keeps the ownership' do
      create_geocoded_concept
      content = auto_geocoded_content('Editor Resubmits')

      editor_save(content, 'name' => 'Editor Resubmitted', 'location' => "POINT (#{sample_point.x} #{sample_point.y})")

      assert_predicate content.reload, :auto_geocoded?
    end

    test 'a source that delivers coordinates of its own takes them over' do
      create_geocoded_concept
      content = auto_geocoded_content('Source Position')

      import_save(content, 'address' => ADDRESS, 'location' => other_point)

      assert_not content.reload.auto_geocoded?
    end

    test 'a write of the ownership property stores what it writes, e.g. a version restore' do
      geocoded_ids = create_geocoded_concept
      content = auto_geocoded_content('Restored')

      content.set_data_hash(data_hash: { 'location' => other_point, DataCycleCore::Feature::AutoGeocode::OWNERSHIP_PROPERTY => geocoded_ids }, prevent_history: true)

      assert_predicate content.reload, :auto_geocoded?
    end

    test 'an API push that moves the pin takes it over, and one that sends the concept along claims nothing' do
      geocoded_ids = create_geocoded_concept
      moved = auto_geocoded_content('Push Moves')
      classified = create_content(GEOCODE_TEMPLATE, { name: 'Push Classifies', address: ADDRESS, location: sample_point })

      [moved, classified].each do |content|
        content.webhook_source = 'Auto-Geocode Test Push'
        content.set_data_hash(data_hash: { 'location' => other_point, 'universal_classifications' => geocoded_ids }, current_user: editor, prevent_history: true)
      end

      assert_not moved.reload.auto_geocoded?
      assert_not classified.reload.auto_geocoded?
      assert_equal :has_coordinates, classified.auto_geocode_status
    end

    test 'an editor who removes coordinates gets no auto-geocoded ones in their place' do
      create_geocoded_concept
      content = create_content(GEOCODE_TEMPLATE, { name: 'Editor Clears', address: ADDRESS, location: sample_point })

      enqueued = capture_perform_later do
        editor_save(content, 'location' => nil)
      end

      assert_nil content.reload.location
      assert_empty enqueued, 'only a source system that removes its own coordinates leaves the address to find a position by'
    end

    test 'an editor who sets coordinates on a content owned without any takes them over' do
      create_geocoded_concept
      content = own_content(create_content(GEOCODE_TEMPLATE, { name: 'Owned Without Coordinates', address: ADDRESS }))

      editor_save(content, 'location' => other_point)

      assert_not content.reload.auto_geocoded?
    end

    test 'a later locale pass of an editor write does not bring the ownership back' do
      create_geocoded_concept
      content = auto_geocoded_content('Editor Moves In Two Locales')

      I18n.with_locale(:de) do
        content.set_data_hash_with_translations(
          data_hash: {
            'location' => other_point,
            'translations' => { 'de' => { 'name' => 'Zwei Sprachen' }, 'en' => { 'name' => 'Two locales' } }
          },
          current_user: editor
        )
      end

      assert_not content.reload.auto_geocoded?, 'every locale pass re-delivers the location'
    end

    test 'a duplicate keeps the ownership, so an address change of its own re-geocodes it' do
      create_geocoded_concept
      content = auto_geocoded_content('Duplicated')

      duplicate = content.create_duplicate(current_user: editor)

      assert_equal :refreshable, duplicate.auto_geocode_status
    end

    test 'the ownership property is local and kept out of the editor form, API pushes and the API' do
      definition = DataCycleCore::ThingTemplate.find_by(template_name: GEOCODE_TEMPLATE).schema.dig('properties', DataCycleCore::Feature::AutoGeocode::OWNERSHIP_PROPERTY)

      assert_equal DataCycleCore::Feature::AutoGeocode::GEOCODING_TREE, definition['tree_label']
      assert(definition['local'])
      assert(definition.dig('ui', 'edit', 'disabled'), 'APIv4 pushes skip a property disabled for editing')
      assert(definition.dig('api', 'disabled'))
      assert_nil DataCycleCore::ThingTemplate.find_by(template_name: NON_GEOCODABLE_TEMPLATE).schema.dig('properties', DataCycleCore::Feature::AutoGeocode::OWNERSHIP_PROPERTY), 'its template does not opt in'
    end

    # --- import saves: the source system writes its own (missing) coordinates ----------------

    test 'an import that delivers no coordinates for an unchanged address keeps the auto-geocoded ones' do
      create_geocoded_concept
      content = auto_geocoded_content('Import Keeps')

      enqueued = capture_perform_later do
        import_save(content, 'name' => 'Import Keeps (renamed)', 'address' => ADDRESS, 'location' => nil, 'universal_classifications' => [])
      end

      content.reload

      assert_equal 'Import Keeps (renamed)', content.name, 'the rest of the import is written as delivered'
      assert_in_delta sample_point.y, content.latitude.to_f, 0.0001
      assert_in_delta sample_point.x, content.longitude.to_f, 0.0001
      assert_predicate content, :auto_geocoded?
      assert_empty enqueued, 'coordinates that never went away need no re-geocoding'
    end

    test 'an import through create_or_update_content keeps the auto-geocoded coordinates' do
      create_geocoded_concept
      external_system = DataCycleCore::ExternalSystem.find_by(identifier: 'local-system')
      content = auto_geocoded_content('Imported', external_key: 'auto-geocode-import', external_source_id: external_system.id)

      DataCycleCore::Generic::Common::ImportFunctions.create_or_update_content(
        utility_object: DataCycleCore::Generic::ImportObject.new(external_source: external_system, import: { import_strategy: 'DataCycleCore::Generic::Common::ImportContents', source_type: 'contents' }),
        template: content.thing_template,
        data: { 'external_key' => 'auto-geocode-import', 'name' => 'Imported again', 'address' => ADDRESS, 'location' => nil }
      )

      content.reload

      assert_equal 'Imported again', content.name
      assert_in_delta sample_point.y, content.latitude.to_f, 0.0001
      assert_predicate content, :auto_geocoded?
    end

    test 'an import that re-delivers the address in another spelling of the same value keeps the auto-geocoded coordinates' do
      create_geocoded_concept
      content = auto_geocoded_content('Import Respelled')

      import_save(content, 'address' => ADDRESS.merge('street_address' => ' Hauptplatz  1 '), 'location' => nil)

      assert_in_delta sample_point.y, content.reload.latitude.to_f, 0.0001, 'the save stores "Hauptplatz  1" as the unchanged "Hauptplatz 1"'
    end

    test 'an import that changes the address drops the auto-geocoded coordinates and re-geocodes' do
      create_geocoded_concept
      content = auto_geocoded_content('Import Moves')

      enqueued = capture_perform_later do
        import_save(content, 'address' => ADDRESS.merge('street_address' => 'Hauptplatz 2'), 'location' => nil)
      end

      content.reload

      assert_nil content.location, 'coordinates derived from the previous address must not survive its change'
      assert_not content.auto_geocoded?
      assert_equal [[content.id]], enqueued
    end

    test 'an import that delivers no coordinates removes source coordinates it set itself, and auto-geocodes the content' do
      create_geocoded_concept
      content = create_content(GEOCODE_TEMPLATE, { name: 'Import Source Coords', address: ADDRESS, location: sample_point })

      enqueued = capture_perform_later do
        import_save(content, 'address' => ADDRESS, 'location' => nil)
      end

      assert_nil content.reload.location, 'only auto-geocoded coordinates are kept; the source owns its own'
      assert_equal [[content.id]], enqueued, 'its address is left to find a position by'
    end

    test 'an import that delivers no coordinates removes auto-geocoded ones its address could no longer produce' do
      create_geocoded_concept
      content = own_content(create_content(GEOCODE_TEMPLATE, { name: 'Import Centroid', address: ADDRESS_WITHOUT_HOUSE_NUMBER, location: sample_point }))

      enqueued = capture_perform_later do
        import_save(content, 'address' => ADDRESS_WITHOUT_HOUSE_NUMBER, 'location' => nil)
      end

      assert_nil content.reload.location, 'a street centroid from before the house number rule is no position to keep'
      assert_empty enqueued, 'an address without house number yields no position'
    end

    test 'an import from an excluded external source removes the coordinates auto-geocoded before it was listed' do
      create_geocoded_concept
      content = auto_geocoded_content('Import Excluded Source', external_key: 'import-excluded-source', external_source_id: DataCycleCore::ExternalSystem.find_by(identifier: 'remote-system').id)

      enqueued = with_excluded_external_sources(['remote-system']) do
        capture_perform_later { import_save(content, 'address' => ADDRESS, 'location' => nil) }
      end

      content.reload

      assert_nil content.location, 'the source decides on the coordinates of its contents'
      assert_not content.auto_geocoded?
      assert_empty enqueued, 'the source geocodes its contents itself'
    end

    # --- with the feature off, nothing geocodes, but the ownership still follows the coordinates ---

    test 'with the feature off, an import that delivers no coordinates removes the auto-geocoded ones with their ownership' do
      create_geocoded_concept
      content = auto_geocoded_content('Import Without Feature')

      with_auto_geocode_disabled do
        import_save(content, 'address' => ADDRESS, 'location' => nil)
      end

      content.reload

      assert_nil content.location, 'only the enabled feature keeps what a re-import delivers without'
      assert_not content.auto_geocoded?
    end

    test 'with the feature off, an editor who moves auto-geocoded coordinates takes them over' do
      create_geocoded_concept
      content = auto_geocoded_content('Editor Moves Without Feature')

      with_auto_geocode_disabled { editor_save(content, 'location' => other_point) }

      assert_not content.reload.auto_geocoded?
    end

    test 'with the feature off, a write that leaves the auto-geocoded coordinates alone keeps the ownership' do
      create_geocoded_concept
      content = auto_geocoded_content('Renamed Without Feature')

      with_auto_geocode_disabled { editor_save(content, 'name' => 'Renamed Without Feature Again') }

      assert_predicate content.reload, :auto_geocoded?
    end

    test 'a location the save computes itself ends the ownership as well, e.g. one an aggregate takes from its members' do
      create_geocoded_concept
      content = auto_geocoded_content('Computed Location')
      computed = other_point
      content.define_singleton_method(:check_update_computed) do |options|
        super(options)
        options.data_hash['location'] = computed
      end

      editor_save(content, 'name' => 'Computed Location Renamed')

      assert_not content.reload.auto_geocoded?
    end

    test 'any write ends the ownership of a content without coordinates, with the feature off too' do
      create_geocoded_concept
      content = own_content(create_content(GEOCODE_TEMPLATE, { name: 'Owned Without Coordinates Renamed', address: ADDRESS }))

      with_auto_geocode_disabled { editor_save(content, 'name' => 'Owned Without Coordinates Renamed Again') }

      assert_not content.reload.auto_geocoded?
    end

    private

    # writes data_hash the way the editor does: as a user, not as an external system
    def editor_save(content, data_hash)
      content.set_data_hash(data_hash:, current_user: editor, prevent_history: true)
    end

    def editor
      DataCycleCore::User.find_by(email: 'tester@datacycle.at')
    end

    # writes data_hash the way Generic::Common::ImportFunctions#create_or_update_content does: as the
    # external system the content comes from (webhook_source), without a user
    def import_save(content, data_hash)
      content.webhook_source = 'Auto-Geocode Test Import'
      content.set_data_hash(data_hash:, prevent_history: true, update_search_all: true)
    end
  end
end
