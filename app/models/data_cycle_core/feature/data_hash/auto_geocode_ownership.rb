# frozen_string_literal: true

module DataCycleCore
  module Feature
    module DataHash
      # Keeps the record of the coordinates auto-geocoding set (Feature::AutoGeocode::OWNERSHIP_PROPERTY)
      # in step with the coordinates themselves, whether the feature is enabled or not: the property is
      # part of every template that opts in either way, and its Geocoding > geocoded concept shows in
      # the API and in filters (#45442). Content::DataHash prepends it into every content, ahead of the
      # feature modules, so DataHash::AutoGeocode, which may keep the coordinates instead, runs first.
      module AutoGeocodeOwnership
        # ends this feature's ownership of coordinates the content no longer carries (see
        # #auto_geocoding_ownership_ends?), as part of the write that leaves them gone. Decides after
        # super, which adds the values the save computes, e.g. the location an aggregate takes from
        # its members.
        #
        # @param options [DataCycleCore::Content::DataHashOptions]
        # @return [void]
        def before_save_data_hash(options)
          super

          options.data_hash[DataCycleCore::Feature::AutoGeocode::OWNERSHIP_PROPERTY] = [] if auto_geocoding_ownership_ends?(options)
        end

        # true when the content no longer carries the coordinates this feature set once this write is
        # stored: the write replaces them - with none, or with others - or they are gone already, e.g.
        # removed while the feature was off. Replaced coordinates become the writer's: an editor's, the
        # source system's, or an aggregate's copy, and are re-derived neither on an address change nor
        # by a re-validation. A write of the ownership property itself stores what it writes: this
        # feature's own, or a version restore. A new content, e.g. a duplicate, replaces nothing.
        #
        # @param options [DataCycleCore::Content::DataHashOptions]
        # @return [Boolean]
        def auto_geocoding_ownership_ends?(options)
          return false if options.new_content || options.data_hash.key?(DataCycleCore::Feature::AutoGeocode::OWNERSHIP_PROPERTY)
          return false unless property_names.include?(DataCycleCore::Feature::AutoGeocode::OWNERSHIP_PROPERTY)
          return false if location_kept?(options.data_hash)

          auto_geocoded?
        end

        # true when this feature set the coordinates of this content (see
        # Feature::AutoGeocode::OWNERSHIP_PROPERTY), so it may refresh or remove them. Without the
        # Geocoding > geocoded concept, or on a template without the property, ownership is unknown
        # and existing coordinates are treated as authoritative.
        #
        # @return [Boolean]
        def auto_geocoded?
          geocoded_ids = DataCycleCore::Feature::AutoGeocode.geocoded_classification_ids
          return false if geocoded_ids.blank?

          try(DataCycleCore::Feature::AutoGeocode::OWNERSHIP_PROPERTY)&.exists?(id: geocoded_ids) || false
        end

        private

        # true when the content still carries its coordinates once data_hash is stored: data_hash
        # leaves them out, or re-delivers them unchanged. Without a geo target nothing could have set
        # coordinates, so there is nothing to end either.
        def location_kept?(data_hash)
          target = DataCycleCore::Feature::AutoGeocode.target_key
          return true if target.blank?
          return location_stored?(target) unless data_hash.key?(target)

          data_hash[target].present? && !auto_geocode_changes?(data_hash, [target])
        end

        # true when the content has coordinates stored in target. Asks the database for that one
        # geometry rather than reading the property, which loads every geometry of the content, a
        # Trail's line included, on almost every save of a template that opts in.
        def location_stored?(target)
          return try(target).present? if !geo_property?(target) || geometries.loaded?

          geometries.exists?(relation: target)
        end

        # true when the save would store any of keys in data_hash as a change - decided by the save's
        # own comparison (#diff?), so a re-delivered "Dorf  56" is still the stored "Dorf 56" and a
        # sub-field the template does not know changes nothing
        def auto_geocode_changes?(data_hash, keys)
          values = data_hash.slice(*keys)
          return false if values.blank?

          diff?(values, schema.merge('properties' => schema['properties'].slice(*values.keys)))
        end
      end
    end
  end
end
