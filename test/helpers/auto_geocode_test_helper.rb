# frozen_string_literal: true

# The geocode provider lives in a separate plugin gem (datacycle-feature-geocode) that is NOT
# loaded in data-cycle-core's standalone test environment, so DataCycleCore::Feature['Geocode']
# is nil here. AutoGeocode only depends on it via a defensive runtime lookup (Feature['Geocode']
# &.enabled?), so we provide a minimal stand-in to exercise the feature in isolation. When the
# real plugin IS loaded (e.g. inside a host project) Feature['Geocode'] resolves to it instead
# and this stub is never defined.
unless DataCycleCore::Feature['Geocode']
  module DataCycleCore
    module Feature
      class Geocode < Base
        # overridden per-test via AutoGeocodeTestHelper#stub_geocode_address
        def self.geocode_address(_address, _locale = I18n.locale)
          {}
        end

        # mirrors the real geocode feature (datacycle-feature-geocode): AutoGeocode falls back to this
        # for its geo target when :auto_geocode: sets no :target_key: of its own. (attribute_keys is
        # inherited from Feature::Base.)
        def self.target_key(content = nil)
          configuration(content)['target_key']
        end

        # mirrors Datacycle::Feature::Geocode::Base: AutoGeocode delegates the "is this address precise
        # enough" heuristic here, so the stub has to answer it too.
        def self.street_address_with_house_number?(street_address)
          street_address.to_s.match?(/\d/)
        end
      end
    end
  end
end

module DataCycleCore
  # Shared setup of the auto-geocode tests (test/models/feature/auto_geocode/): enables the feature
  # with its geocode dependency for the including test class, and provides the contents, points and
  # stubs the tests build on.
  module AutoGeocodeTestHelper
    extend ActiveSupport::Concern

    # Place carries address + geo and opts into :auto_geocode in its test data definition -> geocodable
    GEOCODE_TEMPLATE = 'Örtlichkeit'
    # Tour is a Place subtype (schema_ancestors: Place) that also opts into :auto_geocode but carries
    # no postal_address -> allowed?/geocodable? must exclude it (the "Trail despite extending Place" case)
    NON_GEOCODABLE_PLACE_TEMPLATE = 'Tour'
    # image is not a place, does not opt in, has no address/geo -> never geocodable
    NON_GEOCODABLE_TEMPLATE = 'Bild'
    # event has no own address -> not directly geocodable; its content_location (a Place) is geocodable on its own save
    EVENT_TEMPLATE = 'Event'
    ADDRESS = {
      'street_address' => 'Hauptplatz 1',
      'postal_code' => '6900',
      'address_locality' => 'Bregenz'
    }.freeze
    # street without a house number: the geocoder would answer with a street/village centroid, which
    # the customer explicitly rejected (#45442) -> must be treated as insufficient
    ADDRESS_WITHOUT_HOUSE_NUMBER = ADDRESS.merge('street_address' => 'Hauptplatz').freeze

    included do
      # DataCycleCore.features is frozen at the top level, but the nested feature hashes can be
      # mutated in place (same approach as the other feature tests).
      before(:all) do
        @geocode_enabled = DataCycleCore.features[:geocode][:enabled]
        @geocode_attribute_keys = DataCycleCore.features[:geocode][:attribute_keys]&.deep_dup
        @geocode_target_key = DataCycleCore.features[:geocode][:target_key]
        @auto_geocode_config = DataCycleCore.features[:auto_geocode].slice(:enabled, :allowed, :attribute_keys, :target_key)

        DataCycleCore.features[:geocode][:enabled] = true
        DataCycleCore.features[:geocode][:attribute_keys] = ['address']
        DataCycleCore.features[:geocode][:target_key] = 'location'

        # Mirror production: :auto_geocode: sets no :attribute_keys: / :target_key: of its own, so it
        # reuses the geocode feature's (address -> location). Realistic per-template opt-in: the global
        # :allowed stays false (the production default); the test templates opt in via their data
        # definitions (e.g. Place sets :features: :auto_geocode: :allowed: true).
        DataCycleCore.features[:auto_geocode].merge!(
          enabled: true,
          allowed: false,
          attribute_keys: nil,
          target_key: nil
        )

        DataCycleCore::Feature['Geocode'].reload
        DataCycleCore::Feature::AutoGeocode.reload

        # The geocoding behaviour now lives as instance methods on the content (DataHash::AutoGeocode),
        # so the module must be woven into the real content lifecycle for the tests that drive a content
        # directly (content.geocodable? etc.). In the gem's standalone test env auto_geocode ships
        # disabled, so the boot-time prepend in Content::DataHash was skipped; this reproduces what a
        # host app does at boot. prepend is idempotent and intentionally not undone (Ruby cannot cleanly
        # un-prepend) - the hook early-returns once the feature is disabled again in after(:all).
        DataCycleCore::Content::DataHash.prepend(DataCycleCore::Feature::AutoGeocode.data_hash_module)
      end

      after(:all) do
        DataCycleCore.features[:geocode][:enabled] = @geocode_enabled
        DataCycleCore.features[:geocode][:attribute_keys] = @geocode_attribute_keys
        DataCycleCore.features[:geocode][:target_key] = @geocode_target_key
        DataCycleCore.features[:auto_geocode].merge!(@auto_geocode_config)
        DataCycleCore::Feature['Geocode'].reload
        DataCycleCore::Feature::AutoGeocode.reload
      end
    end

    private

    # Weaves the feature's data_hash_module into the real content lifecycle. In the gem's standalone
    # test env auto_geocode ships disabled, so the boot-time prepend in Content::DataHash was skipped;
    # this reproduces what a host app does at boot when the feature is enabled. Idempotent. The prepend
    # is intentionally not undone (Ruby cannot cleanly un-prepend) - it is inert once the feature is
    # disabled again in after(:all) (the hook's branches all early-return when not enabled/configured).
    def ensure_hook_prepended
      base = DataCycleCore::Content::DataHash
      hook = DataCycleCore::Feature::AutoGeocode.data_hash_module
      base.prepend(hook) unless base.ancestors.include?(hook)
    end

    # runs the block as on an instance that does not auto-geocode. The feature's module stays
    # prepended in the test process (see #ensure_hook_prepended), but each of its branches checks
    # whether the feature is enabled.
    def with_auto_geocode_disabled
      enabled = DataCycleCore.features[:auto_geocode][:enabled]
      DataCycleCore.features[:auto_geocode][:enabled] = false
      DataCycleCore::Feature::AutoGeocode.reload
      yield
    ensure
      DataCycleCore.features[:auto_geocode][:enabled] = enabled
      DataCycleCore::Feature::AutoGeocode.reload
    end

    # runs the block as on an instance that leaves the contents of these external systems to them,
    # as every V-Cloud instance does with the others (#45442)
    #
    # @param sources [Array<String>] external system names or identifiers
    # @return [Object] what the block returns
    def with_excluded_external_sources(sources)
      previous = DataCycleCore.features[:auto_geocode][:excluded_external_sources]
      DataCycleCore.features[:auto_geocode][:excluded_external_sources] = sources
      DataCycleCore::Feature::AutoGeocode.reload
      yield
    ensure
      DataCycleCore.features[:auto_geocode][:excluded_external_sources] = previous
      DataCycleCore::Feature::AutoGeocode.reload
    end

    # a geocodable content without coordinates that an import from the given external system created
    #
    # @param name [String] unique per test, see create_content
    # @param identifier [String] the external system's identifier
    # @return [DataCycleCore::Thing]
    def imported_content(name, identifier)
      external_system = DataCycleCore::ExternalSystem.find_by(identifier:)

      create_content(GEOCODE_TEMPLATE, { name:, address: ADDRESS, external_key: name.parameterize, external_source_id: external_system.id })
    end

    def sample_point
      RGeo::Geographic.spherical_factory(srid: 4326).point(9.74965, 47.50311)
    end

    def other_point
      RGeo::Geographic.spherical_factory(srid: 4326).point(16.37380, 48.20817)
    end

    # a geocodable content carrying coordinates this feature set (sample_point), with its ownership
    def auto_geocoded_content(name, **)
      content = create_content(GEOCODE_TEMPLATE, { name:, address: ADDRESS, ** })
      stub_geocode_address(sample_point) { content.auto_geocode! }
      content.reload
    end

    # temporarily replaces the (Toursprung-backed) Geocode endpoint with a fixed result, or with what
    # a lambda answers on each call
    def stub_geocode_address(point)
      geocode = DataCycleCore::Feature['Geocode']
      original = geocode.method(:geocode_address)
      geocode.define_singleton_method(:geocode_address) { |*_args| point.is_a?(Proc) ? point.call : point }
      yield
    ensure
      geocode.define_singleton_method(:geocode_address, original)
    end

    # records arguments passed to AutoGeocodeThingJob.perform_later (avoids depending on the queue
    # adapter the suite happens to run, and on what the job itself does on the way in)
    def capture_perform_later
      calls = []
      job = DataCycleCore::AutoGeocodeThingJob
      original = job.method(:perform_later)
      job.define_singleton_method(:perform_later) { |*args| calls << args }
      yield
      calls
    ensure
      job.define_singleton_method(:perform_later, original)
    end

    # records the content's coordinates as set by this feature, e.g. a street centroid from before the
    # house number rule
    def own_content(content)
      content.set_data_hash(
        data_hash: { DataCycleCore::Feature::AutoGeocode::OWNERSHIP_PROPERTY => DataCycleCore::Feature::AutoGeocode.geocoded_classification_ids },
        prevent_history: true
      )
      content.reload
    end

    # ensures the Geocoding/geocoded concept exists and returns the ids it resolves to. Idempotent
    # across re-runs.
    def create_geocoded_concept
      tree_name = DataCycleCore::Feature::AutoGeocode::GEOCODING_TREE
      internal_name = DataCycleCore::Feature::AutoGeocode::GEOCODED_ALIAS
      tree = DataCycleCore::ConceptScheme.find_by(name: tree_name) ||
             DataCycleCore::ConceptScheme.create(name: tree_name, visibility: ['show', 'edit', 'api'])
      tree.create_concept({ name: internal_name, internal: true }) if DataCycleCore::Concept.for_tree(tree_name).with_internal_name(internal_name).blank?

      DataCycleCore::Concept.for_tree(tree_name).with_internal_name(internal_name).pluck(:id)
    end

    # temporarily overrides the resolved geocoded classification ids.
    def with_geocoded_classification_ids(ids)
      feature = DataCycleCore::Feature::AutoGeocode
      original = feature.method(:geocoded_classification_ids)
      feature.define_singleton_method(:geocoded_classification_ids) { ids }
      yield
    ensure
      feature.define_singleton_method(:geocoded_classification_ids, original)
    end
  end
end
