# frozen_string_literal: true

require 'test_helper'
require 'helpers/auto_geocode_test_helper'

module DataCycleCore
  class AutoGeocodeGeocodingTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include DataCycleCore::AutoGeocodeTestHelper

    # --- auto_geocode! ---------------------------------------------------------------------

    test 'auto_geocode! writes the resolved coordinates back to the content' do
      content = create_content(GEOCODE_TEMPLATE, { name: 'Restaurant D', address: ADDRESS })

      stub_geocode_address(sample_point) do
        content.auto_geocode!
      end

      content.reload

      assert_predicate content.location, :present?
      assert_in_delta 47.50311, content.latitude.to_f, 0.0001
      assert_in_delta 9.74965, content.longitude.to_f, 0.0001
    end

    test 'auto_geocode! does not touch authoritative coordinates (i.e. the set outside auto-geocoding)' do
      existing = sample_point
      content = create_content(GEOCODE_TEMPLATE, { name: 'Restaurant E', address: ADDRESS, location: existing })

      stub_geocode_address(other_point) do
        assert_not content.auto_geocode!
      end

      content.reload

      assert_in_delta existing.y, content.latitude.to_f, 0.0001
      assert_in_delta existing.x, content.longitude.to_f, 0.0001
    end

    test 'auto_geocode! does nothing when the address is incomplete' do
      content = create_content(GEOCODE_TEMPLATE, { name: 'Restaurant Incomplete', address: { 'address_locality' => 'Bregenz' } })

      stub_geocode_address(sample_point) do
        assert_not content.auto_geocode!
      end

      assert_nil content.reload.location
    end

    test 'auto_geocode! does nothing when the street address carries no house number' do
      content = create_content(GEOCODE_TEMPLATE, { name: 'Restaurant Centroid', address: ADDRESS_WITHOUT_HOUSE_NUMBER })

      stub_geocode_address(sample_point) do
        assert_not content.auto_geocode!
      end

      assert_nil content.reload.location
    end

    # --- re-geocoding ownership (only refresh coordinates we set ourselves) -----------------

    test 're-geocodes content whose existing coordinates were auto-geocoded' do
      create_geocoded_concept
      content = create_content(GEOCODE_TEMPLATE, { name: 'Restaurant Reauto', address: ADDRESS })

      # first pass fills coordinates and records them as auto-geocoded
      stub_geocode_address(sample_point) do
        content.auto_geocode!
      end
      content.reload

      assert content.queue_geocoding?(['address']),
             'auto-geocoded content should re-geocode on an address change'

      # second pass: address changed -> re-derive coordinates (overwriting our own)
      stub_geocode_address(other_point) do
        content.auto_geocode!
      end

      content.reload

      assert_in_delta other_point.y, content.latitude.to_f, 0.0001
      assert_in_delta other_point.x, content.longitude.to_f, 0.0001
    end

    test 'does not re-geocode content whose coordinates are authoritative (not auto-geocoded)' do
      create_geocoded_concept
      content = create_content(GEOCODE_TEMPLATE, { name: 'Restaurant Authoritative', address: ADDRESS, location: sample_point })

      assert_not content.queue_geocoding?(['address'])

      stub_geocode_address(other_point) do
        assert_not content.auto_geocode!
      end

      content.reload

      assert_in_delta sample_point.y, content.latitude.to_f, 0.0001
      assert_in_delta sample_point.x, content.longitude.to_f, 0.0001
    end

    test 'auto_geocode! drops its own coordinates and their ownership when the provider no longer confirms the address' do
      create_geocoded_concept
      content = auto_geocoded_content('Restaurant Unconfirmed')

      stub_geocode_address(geocoding_miss) do
        assert content.auto_geocode!
      end

      content.reload

      assert_nil content.location, 'a position the provider no longer resolves for this address must not stay'
      assert_not content.auto_geocoded?
    end

    test 'auto_geocode! keeps its own coordinates when no provider answered' do
      create_geocoded_concept
      content = auto_geocoded_content('Restaurant Unanswered')

      stub_geocode_address(no_provider_answered) do
        assert_not content.auto_geocode!
      end

      content.reload

      assert_in_delta sample_point.y, content.latitude.to_f, 0.0001
      assert_predicate content, :auto_geocoded?
    end

    test 'auto_geocode! keeps its own coordinates when the provider finds the address only ambiguously' do
      create_geocoded_concept
      content = auto_geocoded_content('Restaurant Ambiguous')

      stub_geocode_address(geocoding_miss('validation.warnings.address_ambiguous')) do
        assert_not content.auto_geocode!
      end

      content.reload

      assert_in_delta sample_point.y, content.latitude.to_f, 0.0001
      assert_predicate content, :auto_geocoded?
    end

    test 'auto_geocode! clears coordinates it set from an address that no longer yields a position, without asking the provider' do
      create_geocoded_concept
      content = own_content(create_content(GEOCODE_TEMPLATE, { name: 'Restaurant Centroid Set', address: ADDRESS_WITHOUT_HOUSE_NUMBER, location: sample_point }))

      enqueued = capture_perform_later do
        stub_geocode_address(-> { raise 'the provider must not be asked' }) do
          assert content.auto_geocode!
        end
      end

      content.reload

      assert_nil content.location
      assert_not content.auto_geocoded?
      assert_empty enqueued, 'the clear writes no watched address key, so it queues no job'
    end

    test 'auto_geocode! logs the coordinates it removes, so a re-validation can be traced and undone' do
      create_geocoded_concept
      content = auto_geocoded_content('Restaurant Logged')
      log = StringIO.new
      original_logger = Rails.logger
      Rails.logger = ActiveSupport::Logger.new(log)

      stub_geocode_address(geocoding_miss) { content.auto_geocode! }

      assert_includes log.string, content.id
      assert_includes log.string, sample_point.x.to_s
    ensure
      Rails.logger = original_logger
    end

    test 'auto_geocode! keeps its own coordinates when a provider of the chain was skipped or failed before the miss' do
      create_geocoded_concept
      content = auto_geocoded_content('Restaurant Incomplete Chain')

      stub_geocode_address(incomplete_miss) do
        assert_not content.auto_geocode!
      end

      content.reload

      assert_in_delta sample_point.y, content.latitude.to_f, 0.0001
      assert_predicate content, :auto_geocoded?
    end

    test 'auto_geocode! writes in the content\'s own locale, so a job running in another adds none' do
      create_geocoded_concept
      content = I18n.with_locale(:en) { create_content(GEOCODE_TEMPLATE, { name: 'Restaurant English Only', address: ADDRESS }) }

      I18n.with_locale(:de) do
        stub_geocode_address(sample_point) { content.auto_geocode! }
      end

      content.reload

      assert_predicate content.location, :present?
      assert_equal [:en], content.available_locales.map(&:to_sym)
    end

    test 'auto_geocode! leaves a content without coordinates untouched on a miss' do
      create_geocoded_concept
      content = create_content(GEOCODE_TEMPLATE, { name: 'Restaurant Never Found', address: ADDRESS })

      stub_geocode_address(geocoding_miss) do
        assert_not content.auto_geocode!
      end

      assert_nil content.reload.location
    end

    test 'auto_geocode! ends the ownership of a content without coordinates when the provider does not find its address' do
      create_geocoded_concept
      content = own_content(create_content(GEOCODE_TEMPLATE, { name: 'Restaurant Owned Never Found', address: ADDRESS }))

      stub_geocode_address(geocoding_miss) { content.auto_geocode! }

      assert_not content.reload.auto_geocoded?
    end

    # --- ownership ---------------------------------------------------------------------------

    test 'auto_geocode! records the coordinates it sets as its own, apart from the classifications' do
      geocoded_ids = create_geocoded_concept
      content = create_content(GEOCODE_TEMPLATE, { name: 'Restaurant F', address: ADDRESS })

      stub_geocode_address(sample_point) do
        content.auto_geocode!
      end

      content.reload

      assert_equal geocoded_ids, content.send(DataCycleCore::Feature::AutoGeocode::OWNERSHIP_PROPERTY).pluck(:id)
      assert_empty content.universal_classifications.pluck(:id) & geocoded_ids, 'imports replace those, and the editor form re-submits them'
    end

    test 'auto_geocode! records no ownership without the Geocoding > geocoded concept' do
      content = create_content(GEOCODE_TEMPLATE, { name: 'Restaurant G', address: ADDRESS })

      with_geocoded_classification_ids([]) do
        stub_geocode_address(sample_point) do
          content.auto_geocode!
        end

        assert_predicate content.reload.location, :present?
        assert_not content.auto_geocoded?
      end
    end

    private

    # what the geocode feature answers when every provider answered without a usable position: a
    # GeocodingError struct carrying the reason (see Datacycle::Feature::Geocode::Base#geocode_with_fallback)
    def geocoding_miss(path = 'validation.warnings.address_not_found')
      Struct.new(:error).new({ path: })
    end

    # what the geocode feature answers when a provider of its chain was skipped or failed and the
    # others missed (see Datacycle::Feature::Geocode::Base::IncompleteMiss)
    def incomplete_miss
      Struct.new(:error) {
        def incomplete?
          true
        end
      }.new({ path: 'validation.warnings.address_not_found' })
    end

    # what the geocode feature answers when every provider was skipped (e.g. by its daily request
    # limit) - which says nothing about the address
    def no_provider_answered
      {}
    end
  end
end
