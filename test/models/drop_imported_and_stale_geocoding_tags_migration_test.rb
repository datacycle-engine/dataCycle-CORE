# frozen_string_literal: true

require 'test_helper'
require 'helpers/auto_geocode_test_helper'
require DataCycleCore::Engine.root.join('db', 'data_migrate', '20261031131900_drop_imported_and_stale_geocoding_tags')

module DataCycleCore
  # [#45442] Geocoding > geocoded marks the coordinates this instance auto-geocoded. The links that came
  # with dc-sync, or that MoveAutoGeocodingOwnershipIntoItsProperty recorded although the feature did
  # not set the coordinates the content carries now, are dropped.
  class DropImportedAndStaleGeocodingTagsMigrationTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include DataCycleCore::AutoGeocodeTestHelper

    test 'drops every Geocoding link of a content a dc-sync system imported, and nothing else' do
      geocoded_ids = create_geocoded_concept
      other_id = other_concept_id
      content = own_content(create_content(GEOCODE_TEMPLATE, { name: 'Synced In', address: ADDRESS, location: sample_point, universal_classifications: geocoded_ids + [other_id], external_source_id: dc_sync_system.id, external_key: 'synced-in' }))
      cached_since = content.cache_valid_since

      DropImportedAndStaleGeocodingTags.new.up

      content.reload

      assert_not content.auto_geocoded?
      assert_equal [other_id], content.universal_classifications.pluck(:id)
      assert_operator content.cache_valid_since, :>, cached_since, 'the links go by SQL, so the API cache has to be invalidated'
    end

    test 'keeps the coordinates this instance auto-geocoded, and the links another import set' do
      geocoded_ids = create_geocoded_concept
      owned = auto_geocoded_content('Auto-Geocoded Here')
      imported = create_content(GEOCODE_TEMPLATE, { name: 'Geocoded On Import', address: ADDRESS, location: sample_point, universal_classifications: geocoded_ids })

      DropImportedAndStaleGeocodingTags.new.up

      assert_predicate owned.reload, :auto_geocoded?
      assert_equal geocoded_ids, imported.reload.universal_classifications.pluck(:id) & geocoded_ids
    end

    test 'drops the ownership of coordinates older than the feature, gone, or more precise than any geocoder answers' do
      create_geocoded_concept
      older = auto_geocoded_content('Owned Before The Feature')
      DataCycleCore::ConceptContent.where(content_data_id: older.id, relation: DataCycleCore::Feature::AutoGeocode::OWNERSHIP_PROPERTY).update_all(created_at: Time.zone.local(2025, 1, 15))
      gone = own_content(create_content(GEOCODE_TEMPLATE, { name: 'Owned Without Coordinates Left', address: ADDRESS }))
      replaced = own_content(create_content(GEOCODE_TEMPLATE, { name: 'Owned But Replaced By A Source', address: ADDRESS, location: RGeo::Geographic.spherical_factory(srid: 4326).point(9.749651, 47.503112) }))

      DropImportedAndStaleGeocodingTags.new.up

      [older, gone, replaced].each { |content| assert_not content.reload.auto_geocoded?, content.name }
    end

    private

    def other_concept_id
      tree = DataCycleCore::ConceptScheme.find_or_create_by!(name: 'Auto-Geocode Test Tree') { |scheme| scheme.visibility = ['show'] }
      tree.create_concept({ name: 'Not Geocoding' }) if DataCycleCore::Concept.for_tree(tree.name).blank?

      DataCycleCore::Concept.for_tree(tree.name).pick(:id)
    end

    def dc_sync_system
      DataCycleCore::ExternalSystem.create!(
        name: 'Auto-Geocode Test dc-sync',
        identifier: 'auto-geocode-test-dc-sync',
        config: { 'import_config' => { 'things' => { 'import_strategy' => DropImportedAndStaleGeocodingTags::DC_SYNC_STRATEGY } } }
      )
    end
  end
end
