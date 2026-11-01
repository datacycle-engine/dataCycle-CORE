# frozen_string_literal: true

require 'test_helper'
require 'helpers/auto_geocode_test_helper'

module DataCycleCore
  class AutoGeocodeConfigurationTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include DataCycleCore::AutoGeocodeTestHelper

    # --- enablement & geocodable? ----------------------------------------------------------

    test 'feature is enabled (and its geocode dependency is satisfied)' do
      assert_predicate DataCycleCore::Feature::AutoGeocode, :enabled?
    end

    test 'attribute_keys and target_key fall back to the geocode feature when :auto_geocode: sets none' do
      # mirrors production: :auto_geocode: declares no :attribute_keys: / :target_key:, so it reuses
      # the geocode feature's - changing geocode's here is reflected on auto_geocode.
      with_geocode_geo_attributes(attribute_keys: ['postal_address'], target_key: 'geo_point') do
        assert_equal ['postal_address'], DataCycleCore::Feature::AutoGeocode.attribute_keys
        assert_equal 'geo_point', DataCycleCore::Feature::AutoGeocode.target_key
      end
    end

    test 'an explicit :auto_geocode: attribute_keys / target_key overrides the geocode default' do
      with_auto_geocode_geo_attributes(attribute_keys: ['custom_address'], target_key: 'custom_location') do
        assert_equal ['custom_address'], DataCycleCore::Feature::AutoGeocode.attribute_keys
        assert_equal 'custom_location', DataCycleCore::Feature::AutoGeocode.target_key
      end
    end

    test 'a content with address + geo attributes is geocodable' do
      content = create_content(GEOCODE_TEMPLATE, { name: 'Restaurant geocodable', address: ADDRESS })

      assert_predicate content, :geocodable?
    end

    test 'a content without address/geo attributes is not geocodable' do
      content = create_content(NON_GEOCODABLE_TEMPLATE, { name: 'Just an image' })

      assert_not content.geocodable?
    end

    test 'an event is not directly geocodable (no address of its own); its venue is, on its own save' do
      venue = create_content(GEOCODE_TEMPLATE, { name: 'Venue', address: ADDRESS })
      event = create_content(EVENT_TEMPLATE, { name: 'Concert', content_location: [venue.id] })

      assert_not event.geocodable?, 'event itself carries no address'
      assert_predicate venue, :geocodable?, 'the venue (a geocodable template) is geocodable on its own'
    end

    test 'a Place subtype that carries no address (Tour) is not allowed, though Place is' do
      place = create_content(GEOCODE_TEMPLATE, { name: 'Geocodable Place', address: ADDRESS })
      tour = create_content(NON_GEOCODABLE_PLACE_TEMPLATE, { name: 'Tour without an address' })

      assert DataCycleCore::Feature::AutoGeocode.allowed?(place), 'Place opts in and carries address + geo'
      assert_not DataCycleCore::Feature::AutoGeocode.allowed?(tour), 'Tour has no address'
      assert_not tour.geocodable?
    end

    # --- sufficient_address? (only geocode addresses that yield a meaningful position) -------

    test 'sufficient_address? accepts a street-level address' do
      assert DataCycleCore::Feature::AutoGeocode.sufficient_address?(ADDRESS)
    end

    test 'sufficient_address? rejects a street without a house number' do
      assert_not DataCycleCore::Feature::AutoGeocode.sufficient_address?(ADDRESS_WITHOUT_HOUSE_NUMBER)
    end

    test 'sufficient_address? rejects an address without a street' do
      assert_not DataCycleCore::Feature::AutoGeocode.sufficient_address?(ADDRESS.except('street_address'))
    end

    test 'sufficient_address? rejects an address without postal code or locality' do
      assert_not DataCycleCore::Feature::AutoGeocode.sufficient_address?(ADDRESS.except('postal_code'))
      assert_not DataCycleCore::Feature::AutoGeocode.sufficient_address?(ADDRESS.except('address_locality'))
    end

    # --- auto_geocode_needed? --------------------------------------------------------------

    test 'auto_geocode_needed? is true for a geocodable content with a sufficient address and no coordinates' do
      content = create_content(GEOCODE_TEMPLATE, { name: 'Needed Yes', address: ADDRESS })

      assert_predicate content, :auto_geocode_needed?
    end

    test 'auto_geocode_needed? is false without an address' do
      content = create_content(GEOCODE_TEMPLATE, { name: 'Needed No Address' })

      assert_not content.auto_geocode_needed?
    end

    test 'auto_geocode_needed? is false for an address that yields no meaningful position' do
      content = create_content(GEOCODE_TEMPLATE, { name: 'Needed Imprecise', address: ADDRESS_WITHOUT_HOUSE_NUMBER })

      assert_not content.auto_geocode_needed?
    end

    test 'auto_geocode_needed? is false when authoritative coordinates already exist' do
      content = create_content(GEOCODE_TEMPLATE, { name: 'Needed Has Coords', address: ADDRESS, location: sample_point })

      assert_not content.auto_geocode_needed?
    end

    test 'auto_geocode_needed? is true for coordinates this feature set from an address that no longer yields a position' do
      create_geocoded_concept
      content = create_content(GEOCODE_TEMPLATE, { name: 'Needed Centroid', address: ADDRESS_WITHOUT_HOUSE_NUMBER, location: sample_point })
      own_content(content)

      assert_equal :imprecise, content.auto_geocode_status, 'a street centroid from before the house number rule'
      assert_predicate content, :auto_geocode_needed?
    end

    test 'auto_geocode_status is :imprecise for auto-geocoded coordinates whose address was removed' do
      create_geocoded_concept
      content = create_content(GEOCODE_TEMPLATE, { name: 'Needed No Address Left', location: sample_point })
      own_content(content)

      assert_equal :imprecise, content.auto_geocode_status
    end

    test 'auto_geocode_needed? is false for a content whose template does not opt in' do
      content = create_content(NON_GEOCODABLE_TEMPLATE, { name: 'Needed Not Allowed' })

      assert_not content.auto_geocode_needed?
    end

    # --- scope of auto-geocodable content (used by the backfill task / data migration) -------

    test 'allowed_template_names lists the opted-in templates and auto_geocodable_things scopes to them' do
      content = create_content(GEOCODE_TEMPLATE, { name: 'Scoped Place', address: ADDRESS })
      tour = create_content(NON_GEOCODABLE_PLACE_TEMPLATE, { name: 'Scoped Tour' })

      template_names = DataCycleCore::Feature::AutoGeocode.allowed_template_names

      assert_includes template_names, content.template_name
      assert_not_includes template_names, tour.template_name

      things = DataCycleCore::Feature::AutoGeocode.auto_geocodable_things

      assert_includes things.pluck(:id), content.id
      assert_not_includes things.pluck(:id), tour.id
    end

    private

    # temporarily overrides the geocode feature's address source + geo target (which auto_geocode
    # reuses by default, when :auto_geocode: sets none of its own)
    def with_geocode_geo_attributes(attribute_keys:, target_key:)
      previous_keys = DataCycleCore.features[:geocode][:attribute_keys]&.deep_dup
      previous_target = DataCycleCore.features[:geocode][:target_key]
      DataCycleCore.features[:geocode].merge!(attribute_keys:, target_key:)
      DataCycleCore::Feature['Geocode'].reload
      DataCycleCore::Feature::AutoGeocode.reload
      yield
    ensure
      DataCycleCore.features[:geocode].merge!(attribute_keys: previous_keys, target_key: previous_target)
      DataCycleCore::Feature['Geocode'].reload
      DataCycleCore::Feature::AutoGeocode.reload
    end

    # temporarily sets an explicit :auto_geocode: address source + geo target (overriding the geocode
    # default)
    def with_auto_geocode_geo_attributes(attribute_keys:, target_key:)
      previous_keys = DataCycleCore.features[:auto_geocode][:attribute_keys]
      previous_target = DataCycleCore.features[:auto_geocode][:target_key]
      DataCycleCore.features[:auto_geocode].merge!(attribute_keys:, target_key:)
      DataCycleCore::Feature::AutoGeocode.reload
      yield
    ensure
      DataCycleCore.features[:auto_geocode].merge!(attribute_keys: previous_keys, target_key: previous_target)
      DataCycleCore::Feature::AutoGeocode.reload
    end
  end
end
