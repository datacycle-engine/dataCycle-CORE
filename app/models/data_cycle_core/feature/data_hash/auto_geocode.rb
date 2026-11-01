# frozen_string_literal: true

module DataCycleCore
  module Feature
    module DataHash
      # Auto-geocoding behaviour mixed into the Thing/DataHash lifecycle (prepended when the feature
      # is enabled). Everything here operates on the content itself (self), so the post-save hook and
      # the background job call instance methods instead of passing the content into the feature
      # class. Feature::AutoGeocode only resolves/validates configuration.
      #
      # This feature refreshes only the coordinates it set itself, and records them in a property of
      # their own (Feature::AutoGeocode::OWNERSHIP_PROPERTY), which no import, editor form or API push
      # writes. The pre-save hook (#before_save_data_hash) keeps coordinates the source system
      # re-delivers without any (#keep_auto_geocoded_location?) and hands coordinates a write
      # replaces over to that write (#auto_geocoded_location_replaced?), as part of that write. A
      # second save from the post-save hook would instead overwrite the change set the outer
      # prepended modules (DuplicateCandidate, Aggregate) read after it, reset LocaleInheritance's
      # flag for a newly added locale, and drop the editor recorded as updated_by.
      #
      # The post-save hook (#after_save_data_hash) queues a background geocoding job when coordinates
      # are needed after a relevant change (#queue_geocoding?). #auto_geocode! writes - or, on a miss,
      # clears - only the geo target + latitude/longitude (+ the ownership property), none of which
      # are watched address attribute_keys, and not as a source system, so its write never queues
      # another job. UniqueApplicationJob dedup (one job per content id) is a further line of defence.
      module AutoGeocode
        extend ActiveSupport::Concern

        # the reason a geocode provider gives when it found no candidate for an address at all
        ADDRESS_NOT_FOUND = 'validation.warnings.address_not_found'

        # keeps the coordinates this feature derived when the source system re-delivers the content
        # without any (see #keep_auto_geocoded_location?), else ends this feature's ownership of
        # coordinates a write replaces (see #auto_geocoded_location_replaced?). Runs before super, so
        # the computed properties reading the geo target (e.g. geo_regions) never see it blanked.
        #
        # @param options [DataCycleCore::Content::DataHashOptions]
        # @return [void]
        def before_save_data_hash(options)
          if keep_auto_geocoded_location?(options.data_hash)
            options.data_hash.delete(DataCycleCore::Feature::AutoGeocode.target_key)
          elsif auto_geocoded_location_replaced?(options)
            options.data_hash[DataCycleCore::Feature::AutoGeocode::OWNERSHIP_PROPERTY] = []
          end

          super
        end

        # queues geocoding after a relevant change (see #queue_geocoding?)
        def after_save_data_hash(options)
          super

          return if embedded?
          return unless DataCycleCore::Feature::AutoGeocode.enabled?

          DataCycleCore::AutoGeocodeThingJob.perform_later(id) if queue_geocoding?(previous_datahash_changes&.keys)
        end

        # true when this save should enqueue geocoding: a watched address attribute changed, or the
        # source system removed coordinates of its own and kept the address, which would otherwise
        # leave the content without a position until the next address change - and the content
        # actually needs geocoding (see #auto_geocode_needed?). Checks the cheap "did a relevant key
        # change?" first to short-circuit unrelated saves.
        #
        # @param changed_keys [Array<String>] the keys this save changed
        # @return [Boolean]
        def queue_geocoding?(changed_keys)
          changed_keys = Array.wrap(changed_keys)
          return false unless DataCycleCore::Feature::AutoGeocode.attribute_keys.intersect?(changed_keys) || location_removed_by_source?(changed_keys)

          auto_geocode_needed?
        end

        # true when geocoding this content may run: either it has no coordinates yet (:needed), or the
        # coordinates it has are ours and could be re-derived (:refreshable) or are no longer derivable
        # from its address and have to go (:imprecise, see #auto_geocode_status). Used by the post-save
        # hook and the job, which both act on an actual address change, and by a revalidating backfill.
        # A plain backfill (dc:geocode:auto_geocode) enqueues :needed alone, so it fills gaps instead of
        # re-geocoding, on every run, everything it geocoded before.
        #
        # @param status [Symbol] an #auto_geocode_status the caller already has
        # @return [Boolean]
        def auto_geocode_needed?(status = auto_geocode_status)
          status.in?([:needed, :refreshable, :imprecise])
        end

        # why this content is (not) auto-geocoded. Reported per bucket by dc:geocode:auto_geocode, so
        # content that deliberately keeps empty coordinates - insufficient address data, per the
        # customer decision in #45442 - is explainable instead of silently skipped.
        #
        # @return [Symbol] :needed (no coordinates, address good enough), :refreshable (coordinates
        #   present but set by this feature, so an address change may re-derive them), :imprecise
        #   (coordinates set by this feature from an address too imprecise for a position, e.g. a
        #   street centre from before the house number rule), :not_allowed (embedded or template does
        #   not opt in), :has_coordinates (authoritative, from the source system or an editor),
        #   :no_address, or :insufficient_address (present but too imprecise)
        def auto_geocode_status
          return :not_allowed unless geocodable?
          return existing_coordinates_status if try(DataCycleCore::Feature::AutoGeocode.target_key).present?
          return :no_address if auto_geocode_raw_address.blank?
          return :insufficient_address if auto_geocode_address_value.blank?

          :needed
        end

        # true when this save is the source system re-delivering the content without coordinates while
        # the address they were derived from is unchanged. Feratel Deskline carries no position for most
        # places, so each re-import writes `location: nil`, which would remove the position on every
        # Deskline update and get it back only by asking the provider again (#45442).
        #
        # Only a write from the source system (webhook_source, which the import sets) qualifies: an
        # editor who clears these coordinates is respected (#auto_geocoded_location_replaced?), and
        # coordinates the source system set itself are its own to remove. So are coordinates this
        # feature could no longer derive (any status but :refreshable), e.g. a centroid from before the
        # house number rule.
        #
        # @param data_hash [ActiveSupport::HashWithIndifferentAccess] the data about to be saved
        # @return [Boolean]
        def keep_auto_geocoded_location?(data_hash)
          return false if webhook_source.blank?
          return false unless DataCycleCore::Feature::AutoGeocode.enabled?

          target = DataCycleCore::Feature::AutoGeocode.target_key
          return false unless data_hash.key?(target) && data_hash[target].blank?
          return false if try(target).blank? || auto_geocode_status != :refreshable

          !auto_geocode_changes?(data_hash, DataCycleCore::Feature::AutoGeocode.attribute_keys)
        end

        # true when this write replaces coordinates this feature set - with none, or with others - and
        # leaves the ownership property alone, so the coordinates become the writer's: an editor's,
        # the source system's, or an aggregate's copy. Coordinates this feature did not set are
        # re-derived neither on an address change nor by a re-validation. A write of the ownership
        # property itself stores what it writes: this feature's own, or a version restore. A new
        # content, e.g. a duplicate, replaces nothing.
        #
        # @param options [DataCycleCore::Content::DataHashOptions]
        # @return [Boolean]
        def auto_geocoded_location_replaced?(options)
          data_hash = options.data_hash
          target = DataCycleCore::Feature::AutoGeocode.target_key
          return false unless DataCycleCore::Feature::AutoGeocode.enabled? && data_hash.key?(target)
          return false if options.new_content || data_hash.key?(DataCycleCore::Feature::AutoGeocode::OWNERSHIP_PROPERTY)

          auto_geocode_changes?(data_hash, [target]) && auto_geocoded?
        end

        # true when this content should be auto-geocoded; embedded contents never qualify.
        def geocodable?
          return false if try(:embedded?)

          DataCycleCore::Feature::AutoGeocode.allowed?(self)
        end

        # performs the geocoding (called from AutoGeocodeThingJob). Re-checks #auto_geocode_needed?
        # because the content may have changed between enqueue and execution. Geocodes and writes in
        # the content's first available locale, so a content without the job's locale gains no
        # translation of it. Removes coordinates this feature set when their address no longer yields
        # a position (:imprecise) or the provider no longer finds it (#drop_unconfirmed_location).
        #
        # @return [Boolean] false when there was nothing to do, else the result of the write
        def auto_geocode!
          return false unless DataCycleCore::Feature['Geocode']&.enabled?

          status = auto_geocode_status
          return false unless auto_geocode_needed?(status)

          I18n.with_locale(first_available_locale) do
            next clear_auto_geocoded_location('its address no longer yields a position') if status == :imprecise

            result = DataCycleCore::Feature['Geocode'].geocode_address(auto_geocode_address_value)
            next drop_unconfirmed_location(result) unless result.is_a?(RGeo::Feature::Point) && result.present?

            set_data_hash(data_hash: auto_geocoded_data_hash(result), prevent_history: true)
          end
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

        # true when the source system removed coordinates (webhook_source, which the import sets):
        # this save changed the geo target, and left it empty
        def location_removed_by_source?(changed_keys)
          return false if webhook_source.blank?

          target = DataCycleCore::Feature::AutoGeocode.target_key
          changed_keys.include?(target) && try(target).blank?
        end

        # true when the save would store any of keys in data_hash as a change - decided by the save's
        # own comparison (#diff?), so a re-delivered "Dorf  56" is still the stored "Dorf 56" and a
        # sub-field the template does not know changes nothing
        def auto_geocode_changes?(data_hash, keys)
          values = data_hash.slice(*keys)
          return false if values.blank?

          diff?(values, schema.merge('properties' => schema['properties'].slice(*values.keys)))
        end

        # Coordinates this feature set stand unconfirmed once the provider no longer finds their
        # address at all (ADDRESS_NOT_FOUND) - after an address change, or under a stricter result check
        # such as the postal code one (#45442) - so they are cleared. Any other answer leaves them: {}
        # (every provider skipped by its daily request limit) says nothing about the address, and
        # address_ambiguous found it, just not uniquely. A miss of a provider chain counts only when
        # every provider was asked: after one was skipped or failed, it is incomplete
        # (Geocode::Base::IncompleteMiss).
        #
        # @param result [Object] what the geocode feature answered instead of a point
        # @return [Boolean] false when there was nothing to drop, else the result of the write
        def drop_unconfirmed_location(result)
          return false unless result.try(:error)&.dig(:path) == ADDRESS_NOT_FOUND && !result.try(:incomplete?) && auto_geocoded?

          clear_auto_geocoded_location('the provider no longer finds its address')
        end

        # clears the coordinates this feature set; the pre-save hook ends its ownership with them
        # (#auto_geocoded_location_replaced?). The write keeps no history, so the log line is the
        # record of what a re-validation removed.
        #
        # @param reason [String]
        # @return [Boolean] the result of the write
        def clear_auto_geocoded_location(reason)
          target = DataCycleCore::Feature::AutoGeocode.target_key
          Rails.logger.info("[AutoGeocode] #{id}: removing #{try(target)&.as_text} - #{reason}")

          set_data_hash(data_hash: { target => nil }, prevent_history: true)
        end

        # status for a content that already carries coordinates: they may be re-derived only when this
        # feature set them (see #auto_geocoded?), and have to go once their address could no longer
        # produce a position. Coordinates from the source system or an editor are authoritative and
        # left untouched.
        def existing_coordinates_status
          return :has_coordinates unless auto_geocoded?

          auto_geocode_address_value.present? ? :refreshable : :imprecise
        end

        # the watched address attribute as a plain hash, regardless of how precise it is
        def auto_geocode_raw_address
          value = try(DataCycleCore::Feature::AutoGeocode.attribute_keys.first)

          value.respond_to?(:to_h) ? value.to_h : value
        end

        # the address hash to geocode - present only when it can yield a meaningful position, so an
        # address that would only resolve to a street/village/country centroid geocodes to nothing
        def auto_geocode_address_value
          address = auto_geocode_raw_address
          return if address.blank?
          return unless DataCycleCore::Feature::AutoGeocode.sufficient_address?(address)

          address
        end

        # data hash written back after geocoding: the resolved point + its longitude/latitude, plus
        # the ownership property when the Geocoding > geocoded concept exists
        def auto_geocoded_data_hash(location)
          data = {
            DataCycleCore::Feature::AutoGeocode.target_key => location,
            DataCycleCore::Feature::AutoGeocode::LONGITUDE_KEY => location.x,
            DataCycleCore::Feature::AutoGeocode::LATITUDE_KEY => location.y
          }

          geocoded_ids = DataCycleCore::Feature::AutoGeocode.geocoded_classification_ids
          data[DataCycleCore::Feature::AutoGeocode::OWNERSHIP_PROPERTY] = geocoded_ids if geocoded_ids.present?

          data
        end
      end
    end
  end
end
