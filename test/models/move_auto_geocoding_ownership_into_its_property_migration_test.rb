# frozen_string_literal: true

require 'test_helper'
require 'helpers/auto_geocode_test_helper'
require DataCycleCore::Engine.root.join('db', 'data_migrate', '20261012120000_move_auto_geocoding_ownership_into_its_property')

module DataCycleCore
  # [#45442] Auto-geocoding records the coordinates it set in a property of its own instead of the
  # Geocoding > geocoded concept in universal_classifications, which imports replace and the editor
  # form re-submits.
  class MoveAutoGeocodingOwnershipIntoItsPropertyMigrationTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include DataCycleCore::AutoGeocodeTestHelper

    test 'moves the concept into the ownership property of the templates that opt in, and leaves it elsewhere' do
      geocoded_ids = create_geocoded_concept
      owned = create_content(GEOCODE_TEMPLATE, { name: 'Geocoded Before', address: ADDRESS, location: sample_point, universal_classifications: geocoded_ids })
      elsewhere = create_content(EVENT_TEMPLATE, { name: 'Classified Elsewhere', universal_classifications: geocoded_ids })

      MoveAutoGeocodingOwnershipIntoItsProperty.new.up

      assert_predicate owned.reload, :auto_geocoded?
      assert_empty owned.universal_classifications.pluck(:id) & geocoded_ids
      assert_equal geocoded_ids, elsewhere.reload.universal_classifications.pluck(:id) & geocoded_ids
    end

    test 'raises while a template that opts in lacks the property, before moving anything' do
      geocoded_ids = create_geocoded_concept
      content = create_content(GEOCODE_TEMPLATE, { name: 'Geocoded Before', address: ADDRESS, location: sample_point, universal_classifications: geocoded_ids })

      DataCycleCore::MasterData::Templates::Extensions::AutoGeocode.stub(:ownership_template?, true) do
        error = assert_raises(RuntimeError) { MoveAutoGeocodingOwnershipIntoItsProperty.new.up }

        assert_match(/import the templates first/, error.message)
      end

      assert_equal geocoded_ids, content.reload.universal_classifications.pluck(:id) & geocoded_ids
    end
  end
end
