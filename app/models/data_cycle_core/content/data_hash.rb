# frozen_string_literal: true

module DataCycleCore
  module Content
    class DataHash < DataCycleCore::Content::Content
      self.abstract_class = true
      define_model_callbacks :save_data_hash, only: :before
      define_model_callbacks :saved_data_hash, only: [:before, :after]
      define_model_callbacks :created_data_hash, only: :after

      # whatever the feature's state, and ahead of the feature modules (see AutoGeocodeOwnership)
      prepend DataCycleCore::Feature::DataHash::AutoGeocodeOwnership

      DataCycleCore.features.each_key do |key|
        feature = DataCycleCore::Feature[key]
        prepend feature.data_hash_module if feature&.enabled? && feature.data_hash_module
      end

      include CreateHistory
      include UpdateSearch
      include RelatedWebhooks
      include EmbeddedReferenceGuard

      before_save :set_internal_data
      before_destroy :add_remove_linked_from_text_job, unless: :history?
      after_destroy_commit :add_destroy_dependent_computed_properties_job, if: :prepared_destroy_id_attribute_hash?

      def before_save_data_hash(options)
        # inherit attributes if source content is present
        inherit_source_attributes(**options.to_h.slice(:data_hash, :source)) if options.new_content && !options.source.nil?

        # remove empty slugs
        remove_blank_slugs!(**options.to_h.slice(:data_hash)) if options.new_content && slug_property_names.present?

        # add default value
        add_default_values(**options.to_h.slice(:data_hash, :current_user, :new_content)) if default_value_property_names.present?

        # adjust slug if it already exists in database
        transform_slugs(**options.to_h.slice(:data_hash)) if !embedded? && slug_property_names.intersect?(options.data_hash.keys)

        return unless computed_property_names.present? && options.update_computed

        check_update_computed(options)
      end

      def after_save_data_hash(options)
        # trigger update of dependent computed properties for embedded and entities
        add_update_dependent_computed_properties_job if linked_by_contents?

        return if embedded?

        # a nested set_data_hash writes this same record as part of the caller's save, so the
        # outward-facing side effects of that save belong to the caller's pass only: emitting them
        # there too would send a second identical subscriber mail and an update webhook from inside
        # the caller's still-open transaction (before the create webhook, for new content). Both are
        # delivered from a job that re-reads the record, so the caller's pass carries what the
        # nested one wrote whichever of the two ran first.
        unless continuing_caller_save?
          # trigger create webhooks if is newly created content
          execute_create_webhooks if options.new_content

          # the fan-out job, or nil when none was enqueued; it carries the invalidation below
          related_webhooks_job = execute_update_webhooks(invalidate_related_cache: options.invalidate_related_cache) if datahash_changes_trigger_webhooks?

          # trigger Subscriber Mailer
          notify_subscribers(current_user: options.current_user) unless options.current_user.nil?
        end

        # the fan-out invalidates the same set from its own job, before the re-export that depends
        # on it; a second job would lock those rows from another queue, and invalidate_all silently
        # skips whatever the other run holds. nil rather than blank?: perform_later answers false
        # for a duplicate it dropped, and carrying the invalidation is part of that job's
        # concurrency key, so the one already queued invalidates just the same
        if cached_related_contents? && options.invalidate_related_cache && related_webhooks_job.nil?
          # trigger cache_invalidation for related contents
          add_related_cache_invalidation_job
        end

        add_update_exif_values_job if ['Bild', 'ImageObject'].include?(template_name) && exif_property_names.present?
      end

      # True while a nested #set_data_hash writes this record as part of the save that triggered it.
      # DataHash runs one such pass itself; a feature whose data_hash_module does the same extends
      # this rather than repeating the gate above per side effect.
      #
      # @return [Boolean]
      def continuing_caller_save?
        updating_after_save_computed_values?
      end

      def before_destroy_data_hash(options)
        # an embedded's links go with it, and no walk of the save or destroy above it reaches what read them back
        add_destroy_unlinked_contents_job if embedded? && options.invalidate_related_cache

        return if embedded?

        # remove orphaned external_system_sync links of linked children (configurable per external system)
        cleanup_linked_external_system_syncs

        # trigger delete webhooks
        execute_delete_webhooks

        # trigger update of dependent computed properties
        prepare_destroy_dependent_computed_properties_job if linked_by_contents?

        return unless cached_related_contents?

        # invalidate related cache
        invalidate_related_cache

        # collect the contents linking this one while the links still exist
        prepare_destroy_related_webhooks_job
      end

      def set_data_hash(**)
        options = DataCycleCore::Content::DataHashOptions.new(**)

        # this save owns the deferrals it creates below and consumes in and after the transaction;
        # drop anything an earlier pass left behind by bailing out in between, unless this call is
        # the nested pass of a save whose own deferrals are still pending
        reset_deferred_computed_keys unless continuing_caller_save?

        # remove all keys that are not part of the schema
        options.data_hash.slice!(*writable_property_names)

        return no_changes(options.ui_locale) if options.data_hash.blank? && !options.force_update

        # set cache_valid_since before callbacks for default_value and computed, so it can be used in the callbacks (e.g. for imgproxy_signature)
        self.cache_valid_since = options.save_time

        before_save_data_hash(options)

        partial_schema = update_schema(options)
        options.data_hash.deep_freeze

        return false unless validate(data_hash: options.data_hash, schema_hash: partial_schema, current_user: options.current_user, strict: options.new_content)

        unless options.force_update
          differ = diff_obj(options.data_hash, partial_schema)
          return no_changes(options.ui_locale) if differ.errors[:error].blank? && no_content_change?(differ.diff_hash)

          self.datahash_changes = differ.diff_hash.deep_dup
          partial_schema['properties']&.slice!(*differ.diff_hash.keys)
        end

        recompute_failed = false

        transaction(joinable: false, requires_new: true) do
          to_history if write_history
          self.write_history = !options.prevent_history

          set_template_data_hash(options, partial_schema&.dig('properties') || property_definitions)

          self.updated_at = options.save_time
          self.updated_by = options.current_user&.id
          self.last_updated_locale = I18n.locale
          self.version_name = options.version_name.presence

          if id.nil?
            self.created_at = options.save_time
            self.created_by = options.current_user&.id
          end

          save(touch: false)
          search_languages(options.update_search_all) unless id.nil?

          # compute.after_save properties are recomputed here, inside the write transaction, so
          # the computed value either commits together with the save that triggered it or not at
          # all. Only a content that actually has such a property carries a deferral (it is fed
          # from after_save_computed_property_names), so every other content leaves the transaction
          # here and runs exactly what it ran before this existed.
          #
          # previous_datahash_changes is captured and restored around the recompute: the
          # recompute's own set_data_hash overwrites it (and has already reported its own changes
          # to its own after_save_data_hash), while after_save_data_hash below has to report the
          # changes of *this* save to webhooks and subscribers.
          next if @after_save_computed_keys.blank?

          reload
          saved_datahash_changes = previous_datahash_changes
          recompute_failed = !update_after_save_computed_values(options)
          self.previous_datahash_changes = saved_datahash_changes

          # a computed value the schema rejects must not be committed alongside the change that
          # caused it — same outcome as a compute that raises, reported instead of thrown
          raise ActiveRecord::Rollback if recompute_failed
        end

        return false if recompute_failed

        reload
        enqueue_async_computed_values
        after_save_data_hash(options)

        true
      end

      def set_data_hash_with_translations(**)
        options = DataCycleCore::Content::DataHashOptions.new(**)
        return {} if options.data_hash.blank? && !options.force_update

        translations = DataCycleCore::DataHashService.parse_translated_hash(options.data_hash, available_locales)
        version_name = (options.data_hash.key?(:version_name) ? options.data_hash[:version_name] : options.version_name).presence

        # prefer current locale for update if available, otherwise take first available translation
        cl = I18n.locale.to_s
        locale, datahash = translations.key?(cl) ? [cl, translations.delete(cl)] : translations.shift

        # remove all additional translations, if the current embedded content only exists for a single locale
        translations = {} if single_embedded_locale?

        # Every locale's changes, not the last one's: previous_datahash_changes is overwritten by
        # each set_data_hash below, while what the locales left untouched has to be weighed against
        # all of them. Writing 'description' in de and 'name' in en of a de/en/it content otherwise
        # schedules it with 'name' alone, and the it companion of the German description - the
        # cross-locale case this whole block exists for - is never recomputed.
        changed_keys = []

        transaction(joinable: false, requires_new: true) do
          I18n.with_locale(locale) do
            raise ActiveRecord::Rollback unless set_data_hash(**options.to_h, data_hash: datahash, version_name: version_name&.+(" (#{I18n.locale})"))

            changed_keys |= previous_datahash_changes&.keys.to_a
          end

          if translations.present?
            translations.each do |l, locale_hash|
              I18n.with_locale(l) do
                raise ActiveRecord::Rollback unless set_data_hash(**options.to_h.slice(:current_user, :ui_locale, :prevent_history, :source, :force_update), data_hash: locale_hash, update_search_all: false, version_name: version_name&.+(" (#{I18n.locale})"))

                changed_keys |= previous_datahash_changes&.keys.to_a
              end
            end

            no_changes_key = translated_template_name(options.ui_locale).to_sym
            i18n_warnings.each_value { |w| w.delete(no_changes_key) } unless translations.keys.push(locale).all? { |l| i18n_warnings[l]&.include?(no_changes_key) }
          end

          next if changed_keys.blank?

          # trigger update of translated computed properties if any translated computed with non-translated dependencies changed
          changed_untranslatable_keys = changed_keys.intersection(untranslatable_property_names)
          c_keys_to_update = dependent_computed_property_names(changed_untranslatable_keys)
            .intersection(translatable_computed_property_names)
          c_keys_to_update |= generated_companions_to_recompute(changed_keys)
          next if c_keys_to_update.blank?

          add_update_translated_computed_properties_job(
            available_locales.map(&:to_s) - translations.keys - [locale],
            c_keys_to_update
          )
        end

        i18n_valid?
      end

      def inherit_source_attributes(data_hash:, source:)
        I18n.with_locale(source.first_available_locale) do
          data_hash.reverse_merge!(source.get_data_hash_partial(DataCycleCore.inheritable_attributes))
        end
      end

      def execute_create_webhooks
        execute_webhooks(:create)
      end

      # The fan-out lives here rather than at the call sites so that every caller inherits it: a
      # content the export filter rejects reaches a receiver this way only.
      #
      # It starts from this content and from every shared embedded this save changed
      # (Feature::ReusableEmbedded): the other parents embed the same record in their payload and
      # would otherwise never hear of the change. One job for all of them, so the save keeps a
      # single invalidating job - two would skip each other's rows in invalidate_all.
      # @param invalidate_related_cache [Boolean] true when nothing else invalidates the contents the
      #   fan-out re-exports, which is what makes the re-export land at all. False for a caller that
      #   invalidates them itself, and for one that wants no invalidation: a backfill re-sends a
      #   payload that is already current, and an import opting out keeps its opt-out
      # @return [DataCycleCore::RelatedWebhooksJob, nil] the fan-out job
      def execute_update_webhooks(invalidate_related_cache: false)
        execute_webhooks(:update)

        shared_embedded_ids = @changed_shared_embedded_ids.to_a.uniq
        @changed_shared_embedded_ids = nil

        return unless cached_related_contents? || shared_embedded_ids.any?

        add_related_webhooks_job(invalidate: invalidate_related_cache, shared_embedded_ids:)
      end

      def execute_delete_webhooks
        execute_webhooks(:delete)
      end

      # Executes all webhooks for the specified action (:create, :update, or :delete).
      # Returns early if webhooks are prevented for this content, or if the content is embedded.
      def execute_webhooks(webhook_action, external_system_id: nil)
        return if prevent_webhooks.is_a?(TrueClass) || embedded?

        "DataCycleCore::Webhook::#{webhook_action.to_s.classify}"
          .constantize
          .execute_all(self, external_system_id:)
      end

      def validate(data_hash:, schema_hash: nil, strict: false, add_defaults: false, current_user: nil, add_warnings: true, add_errors: true) # rubocop:disable Naming/PredicateMethod
        data_hash = add_default_values(data_hash:, current_user:, partial: !strict).dup if add_defaults && default_value_property_names.present?

        validator = DataCycleCore::MasterData::ValidateData.new(self)
        valid = DataCycleCore::LocalizationService.localize_validation_errors(validator.validate(data_hash, schema_hash || schema, strict), current_user&.ui_locale || DataCycleCore.ui_locales.first)

        valid[:warning]&.each { |k, v| Array.wrap(v).each { |e| warnings.add(k, e) } } if valid[:warning].present? && add_warnings

        if valid[:error].present?
          valid[:error].each { |k, v| v.each { |e| errors.add(k, e) } } if add_errors

          return false
        end

        true
      end

      def set_internal_data
        self.content_type = schema&.dig('content_type')
        self.boost = schema&.dig('boost') || 1.0
        validity_hash = metadata.nil? ? nil : metadata['validity_period']
        self.validity_range = get_validity_range(validity_hash)
      end

      def add_related_cache_invalidation_job
        DataCycleCore::CacheInvalidationJob.perform_later(self.class.base_class.name, id, 'invalidate_related_cache')
      end

      def add_update_exif_values_job
        DataCycleCore::WriteExifDataJob.perform_later(id)
      end

      def add_update_dependent_computed_properties_job
        changed_keys = Array.wrap(previous_datahash_changes&.keys)
        DataCycleCore::UpdateComputedPropertiesJob.perform_later(id, changed_keys)
      end

      def prepare_destroy_dependent_computed_properties_job
        @destroy_id_attribute_hash = DataCycleCore::Thing::PropertyDependency.id_attribute_hash(id)
      end

      def prepared_destroy_id_attribute_hash?
        @destroy_id_attribute_hash.present?
      end

      def add_destroy_dependent_computed_properties_job
        return if @destroy_id_attribute_hash.blank?

        DataCycleCore::DestroyComputedPropertiesJob.perform_later(id, @destroy_id_attribute_hash)
      end

      # A change no receiver hears about reaches neither this content's own receivers nor the
      # contents linking it; #non_payload_property_names names which changes those are.
      def datahash_changes_trigger_webhooks?
        previous_datahash_changes.present? &&
          previous_datahash_changes.keys.difference(non_payload_property_names).any?
      end

      # [#51643] The companions of a base attribute this save changed, for every other locale.
      #
      # A companion is defined as "what fills the gap the editors left", and a producer may fill it
      # from another locale - the imageDescriptionPixie translates the editorial ALT label into the
      # languages it does not annotate. That makes the German editorial text a dependency of the
      # English companion, which is a cross-locale dependency #flat_computed_parameters cannot
      # express: it resolves parameters within one locale, and the async recompute above is
      # scheduled for the locale of the save alone. Core cannot know which producer derives across
      # locales, so it schedules every companion of a changed base attribute and lets the injected
      # condition decide per locale - the alternative is a label that only ever catches up on the
      # next `rake dc:update_data:computed_attributes`.
      #
      # @param changed_keys [Array<String>] the keys this save wrote
      # @return [Array<String>] companion keys to recompute in the other locales
      def generated_companions_to_recompute(changed_keys)
        generated_property_names.select do |key|
          changed_keys.intersect?(generated_blocking_property_names(key))
        end
      end

      def add_update_translated_computed_properties_job(locales, keys)
        return if locales.blank?

        DataCycleCore::UpdateTranslatedComputedPropertiesJob.perform_later(id, Array.wrap(locales), keys)
      end

      def invalidate_self_and_update_search
        search_languages(true)
        invalidate_self
      end

      def invalidate_self_and_embedded
        invalidate_self
        embedded_contents.invalidate_all
      end

      def invalidate_self
        with_cached_related_contents.invalidate_all
      end

      def invalidate_related_cache
        with_cached_related_contents.where.not(id: id).invalidate_all
      end

      def self.invalidate_all
        ActiveRecord::Base.transaction(joinable: false, requires_new: true) do
          ActiveRecord::Base.connection.exec_query('SET LOCAL statement_timeout = 0;')

          unscoped
            .where(
              id: all.except(:distinct)
                .order(id: :asc)
                .select(:id)
                .lock('FOR UPDATE SKIP LOCKED')
            )
            .update_all(cache_valid_since: Time.zone.now)
        end
      end

      def self.update_search_all
        all.find_each { |t| t.search_languages(true) }
      end

      private

      def update_schema(options)
        partial_schema = schema.deep_dup
        partial_keys = options.data_hash.keys
        # validate required fields for new contents
        partial_keys = partial_keys.concat(required_property_names).uniq if options.new_content
        partial_schema['properties'].slice!(*partial_keys)
        partial_schema
      end

      def no_changes(locale) # rubocop:disable Naming/PredicateMethod
        warnings&.add(translated_template_name(locale), I18n.t('controllers.warning.no_changes', locale:))
        restore_cache_valid_since! # reset cache_valid_since if no changes were made

        true
      end

      # A diff that only points dc_mongo_collection/dc_mongo_key at another document is no change:
      # Outdooractive delivers one author as 'Max Muster', ' Max Muster' and as a publisher, and
      # saving each would invalidate every content linking it on every run (#53017). The source
      # moves along with a real change, and a blank one (Content::ExternalData#clear_mongo_source) is filled.
      # A reset import does not move it either; after a renamed source_type, clear_mongo_source first.
      # @param diff_hash [Hash] DiffData#diff_hash of the save
      # @return [Boolean]
      def no_content_change?(diff_hash)
        return true if diff_hash.blank?

        diff_hash.keys.difference(mongo_source_property_names).empty? &&
          mongo_source_property_names.all? { |name| try(name).present? }
      end

      def attribute_blank?(data_hash, key, _defininition = nil)
        # BUG: if used on content in new language, translated_locales will include the new language after this method call
        return true if key.blank?

        data_hash[key].blank? &&
          !data_hash[key].is_a?(FalseClass) &&
          try(key).blank? &&
          !try(key).is_a?(FalseClass)
      end

      def notify_subscribers(current_user:)
        subscriptions.except_user_id(current_user.id).to_notify(version_name.present? && DataCycleCore::Feature::NamedVersion.enabled? ? ['always', 'named_version'] : ['always']).presence&.each do |subscription|
          DataCycleCore::SubscriptionMailer.notify(subscription.user, [id]).deliver_later
        end
      end

      def set_template_data_hash(options, properties)
        properties.each do |key, value|
          storage_cases_set(options, key, value)
        end
      end

      def storage_cases_set(options, key, properties)
        return if virtual_property_names.include?(key)

        value = options.data_hash[key]
        # puts "#{key}, #{value}, #{properties.dig('type')}"
        case properties['type']
        when *SLUG_PROPERTY_TYPES
          save_slug(key, value)
        when 'key'
          true # do nothing
        when *LINKED_PROPERTY_TYPES
          set_linked(key, value, properties, options)
        when *EMBEDDED_PROPERTY_TYPES
          set_embedded(key, value, properties['template_name'], properties['translated'], options)
        when *SIMPLE_OBJECT_PROPERTY_TYPES, *PLAIN_PROPERTY_TYPES, *OEMBED_PROPERTY_TYPES
          save_values(key, value, properties)
        when *TABLE_PROPERTY_TYPES
          send(:"#{key}=", value)
        when *CLASSIFICATION_PROPERTY_TYPES
          set_classification_relation_ids(value, key, properties['default_value'], properties['not_translated'])
        when *ASSET_PROPERTY_TYPES
          set_asset_id(value, key, properties['asset_type'])
        when *SCHEDULE_PROPERTY_TYPES
          set_schedule(value, key)
        when *COLLECTION_PROPERTY_TYPES
          send(:"#{key}=", parse_collection_ids(key, value))
        when *ThingTemplateExtensions::PropertyTypes::GEO_PROPERTY_TYPES
          set_geographic(key, value, properties)
        when *TIMESERIES_PROPERTY_TYPES
          set_timeseries(key, value, properties)
        end
      end

      def save_slug(key, value)
        send(:"#{key}=", convert_to_type('slug', value))
      end

      def save_values(key, value, properties)
        case properties['storage_location']
        when 'column'
          save_to_column(key, value, properties)
        when 'value'
          save_to_jsonb(key, value, properties, 'metadata')
        when 'translated_value'
          save_to_jsonb(key, value, properties, 'content')
        end
      end

      def save_to_column(key, value, properties)
        save_data = normalize_value(value, properties)
        save_data = convert_to_type(properties['type'], save_data, properties) if properties['type'].in?(['geographic', 'string'])
        send(:"#{key}=", save_data)
      end

      def normalize_value(value, properties)
        norm_value = value
        return DataCycleCore::MasterData::DataConverter.convert_to_string('string', norm_value, properties) if properties['type'] == 'string'

        norm_value
      end

      def save_to_jsonb(key, data, properties, location)
        save_data = data.deep_dup
        save_data = set_data_tree_hash(save_data, properties['properties'], location, properties) if properties['type'] == 'object'
        save_data = convert_to_string(properties['type'], normalize_value(save_data, properties), properties) if PLAIN_PROPERTY_TYPES.include?(properties['type'])

        if send(location.to_s).blank? # set to json field (could be empty)
          send(:"#{location}=", { key => save_data })
        else
          send(location.to_s).method(:[]=).call(key, save_data)
        end
      end

      def set_data_tree_hash(data, data_definitions, location, properties)
        data_hash = {}
        data_definitions.each_key do |key|
          if data_definitions[key]['type'] == 'object'
            data_hash[key] = set_data_tree_hash(data&.dig(key), data_definitions[key]['properties'], location, properties)
          elsif (data_definitions[key]['storage_location'] == 'value' && location == 'metadata') || (data_definitions[key]['storage_location'] == 'translated_value' && location == 'content')
            data_hash[key] = convert_to_string(data_definitions[key]['type'], normalize_value(data&.dig(key), data_definitions[key]), properties)
          elsif data_definitions[key]['storage_location'] == 'column'
            save_to_column(key, data&.dig(key), data_definitions[key])
          end
        end
        data_hash
      end

      # format [{ 'timestamp' => Time, 'value' => 1 }, { 'timestamp' => Time, 'value' => 2 }]
      def set_timeseries(key, value, properties = nil)
        return if value.blank?

        if properties&.dig('collapse_redundant_values')
          points = value.map { |item| item.with_indifferent_access.slice('timestamp', 'value').symbolize_keys }
          Timeseries::RedundantValueCollapser.new(thing_id: id, property: key).call(points)
          return
        end

        data = value.map do |item|
          v = item.with_indifferent_access.slice('timestamp', 'value')
          {
            thing_id: id,
            property: key,
            **v
          }
        end

        Timeseries.insert_all(data, unique_by: :thing_attribute_timestamp_idx, returning: :thing_id)
      end

      def set_linked(field_name, input_data, properties, options)
        return if properties['link_direction'] == 'inverse' # inverse direction is read_only

        relation_b = properties['inverse_of']

        item_ids_before_update = send(field_name).pluck(:id)
        item_ids_after_update = parse_linked_ids(input_data)

        raise ArgumentError, 'linked id cannot be the same as the id of the content' if item_ids_after_update.include?(id)

        if DataCycleCore::DataHashService.present?(item_ids_after_update)
          content_content_a.upsert_all(
            item_ids_after_update
              .map
              .with_index do |content_b_id, index|
                { relation_a: field_name, content_b_id:, order_a: index, relation_b:, updated_at: Time.zone.now }
              end,
            unique_by: :by_content_relation_a
          )
        end

        to_delete = item_ids_before_update - item_ids_after_update

        return if to_delete.empty?

        content_content_a.where(relation_a: field_name, content_b_id: to_delete).delete_all
        add_unlinked_contents_job(to_delete, relation_b) if relation_b.present? && options.invalidate_related_cache
      end

      def parse_linked_ids(a)
        return [] if is_blank?(a)

        data = a.is_a?(::String) ? [a] : a
        data = a&.pluck(:id) if data.is_a?(ActiveRecord::Relation)
        raise ArgumentError, 'expected a uuid or list of uuids' unless data.is_a?(::Array)

        data
      end

      def set_geographic(field_name, input_data, properties)
        value = string_to_geographic(input_data)

        # use detect for force load all geometries
        return geometries.detect { |g| g.relation == field_name }&.mark_for_destruction if value.blank?

        if (existing = geometries.detect { |g| g.relation == field_name }).present?
          existing.geom = value
        else
          geometries.build(relation: field_name, geom: value, priority: properties['priority'])
        end
      end

      # The ids of the existing collections a data hash value refers to, in its order. A value of
      # nothing but unknown ids passes Validators::Collection (see
      # Attributes::CollectionAttributesTest, "set_data_hash with only unknown ids clears the
      # property"), and the setter would build links the save rejects on the collection_id foreign key.
      def parse_collection_ids(key, value)
        ids = type_for_attribute(key).cast(value)
        return ids if ids.empty?

        ids & DataCycleCore::Collection.where(id: ids).pluck(:id)
      end

      def set_embedded(field_name, input_data, name, translated, options)
        updated_item_keys = []
        available_update_item_keys = load_embedded_objects(field_name, nil, !translated).pluck(:id).uniq
        data = input_data || []

        assert_embedded_references!(field_name, data)
        held_elsewhere_ids = item_ids_held_by_other_contents(data)
        link_only_ids = link_only_embedded_ids(field_name, held_elsewhere_ids)

        data.each_index do |index|
          item = data[index]
          item_id = embedded_item_id(item)

          if item_id.present?
            changed_item = upsert_content(name, item, options, translatable_property?(field_name), keep_external_source: held_elsewhere_ids.include?(item_id)) if embedded_item_payload?(item) && link_only_ids.exclude?(item_id)

            if available_update_item_keys[index] != item_id
              upsert_relation = DataCycleCore::ContentContent.find_or_create_by!({
                content_a_id: id,
                relation_a: field_name,
                content_b_id: item_id
              })
              upsert_relation.order_a = index
              upsert_relation.save
            end

            # after the relation: a block linked and changed in the same save counts this parent too
            remember_changed_shared_embedded(changed_item) if changed_item

            updated_item_keys << item_id
          else
            insert_item = upsert_content(name, item, options, translatable_property?(field_name))
            DataCycleCore::ContentContent.create!({
              content_a_id: id,
              relation_a: field_name,
              order_a: index,
              content_b_id: insert_item.id
            })
            updated_item_keys << insert_item.id
          end
        end

        # compared in the spelling the id column stores, so a block an item names in upper case is
        # kept, not unlinked and destroyed
        to_delete = available_update_item_keys - updated_item_keys.map { |item_id| DataCycleCore::Thing.stored_id(item_id) }
        return if to_delete.blank?

        content_content_a.where(relation_a: field_name, content_b_id: to_delete).delete_all
        DataCycleCore::Thing
          .where(id: to_delete)
          .find_each do |item|
          item.inherit_webhook_receivers(self)
          item.destroy(
            current_user: options.current_user,
            save_time: options.save_time,
            check_ancestors: true,
            invalidate_related_cache: options.invalidate_related_cache
          )
        end
      end

      # An embedded item's id, given at the top of the item or inside its datahash.
      def embedded_item_id(item)
        item&.dig('datahash', 'id') || item&.dig('id')
      end

      # Whether an embedded item carries more than its id -- the test that decides #set_embedded
      # writes it rather than only wiring up the relation. template_name counts: a multi-template
      # reference carries it, and the write it triggers resolves to the same content unchanged.
      def embedded_item_payload?(item)
        item['datahash']&.keys&.except('id')&.any? ||
          item['translations']&.values&.any? { |v| v.keys.except('id').any? } ||
          item.keys.except('id').any?
      end

      # A nested save writes the embedded as part of this save, and its outward side effects run
      # from this pass (see #after_save_data_hash); what it changed in a block other contents share
      # is kept for #execute_update_webhooks.
      def remember_changed_shared_embedded(item)
        return unless item.try(:shared_embedded?) && item.datahash_changes_trigger_webhooks?

        (@changed_shared_embedded_ids ||= []) << item.id
      end

      # Writes one item of #set_embedded into its embedded block, which it creates when the item's id
      # names none.
      #
      # @param keep_external_source [Boolean] true for a block another content holds as well, which
      #   keeps its external system rather than taking this content's
      #   (Content::PrimaryExternalSystemChanges#carry_external_source_to_embedded_contents says why)
      # @return [DataCycleCore::Thing] the block
      def upsert_content(name, item, options, single_locale = false, keep_external_source: false)
        item_id = embedded_item_id(item)
        template_name = name
        if template_name.is_a?(Array)
          specific_template_name = item&.dig('datahash', 'template_name').presence || item&.dig('template_name')
          raise DataCycleCore::Error::TemplateNotAllowedError.new(specific_template_name, template_name) unless template_name.include?(specific_template_name)

          template_name = specific_template_name
        end

        # content_type: an id here is one #assert_embedded_references! let through; the scope keeps
        # the find from ever resolving anything but embedded content.
        upsert_item = if item_id.present?
                        DataCycleCore::Thing.find_by(id: item_id, content_type: 'embedded') ||
                          DataCycleCore::Thing.new(id: item_id, template_name:)
                      else
                        DataCycleCore::Thing.new(template_name:)
                      end
        upsert_item.external_source_id = external_source_id unless keep_external_source
        # the generated translations find their per-locale copy again by it (see AddLocalKeyToThings)
        local_key = item&.dig('datahash', 'local_key') || item&.dig('local_key')
        upsert_item.local_key = local_key if local_key.present?
        created = upsert_item.new_record?
        upsert_item.created_at = options.save_time if created
        upsert_item.save

        upsert_item.single_embedded_locale = single_embedded_locale? || single_locale
        upsert_item.inherit_webhook_receivers(self)
        upsert_item.set_data_hash_with_translations(
          data_hash: item,
          current_user: options.current_user,
          save_time: options.save_time,
          prevent_history: true,
          new_content: created,
          invalidate_related_cache: options.invalidate_related_cache
        )

        upsert_item
      end

      # Only assigns the attribute (Attributes::ClassificationAttributes); the rows are written by
      # the save(touch: false) that set_data_hash runs after set_template_data_hash, through autosave.
      def set_classification_relation_ids(ids, relation_name, default_value, not_translated)
        return if not_translated && I18n.default_locale != I18n.locale && default_value.blank?

        send(:"#{relation_name}=", ids)
      end

      def set_asset_id(asset_id, relation_name, asset_type)
        asset_id = asset_id.first.id if asset_id.is_a?(ActiveRecord::Relation) || asset_id.is_a?(::Array)
        asset_id = asset_id.id if asset_id.is_a?(DataCycleCore::Asset)
        old_ids = load_asset_relation(relation_name).pluck(:id)
        to_delete = old_ids - Array.wrap(asset_id)

        if to_delete.present?
          asset_contents
            .with_assets(to_delete, asset_type)
            .with_relation(relation_name)
            .destroy_all
        end

        return unless id.present? && asset_id.present?

        # find_or_create_by would retry the failed INSERT with find_by!, turning an asset another content
        # holds (index_asset_contents_on_asset_id) into a RecordNotFound that names neither index nor asset.
        link = { thing_id: id, asset_id:, asset_type:, relation: relation_name }
        DataCycleCore::AssetContent.find_by(link) || DataCycleCore::AssetContent.create!(link)
      end

      def set_schedule(input_data, relation_name)
        updated_item_keys = []
        available_items = load_schedule(relation_name).pluck(:id)

        input_data&.each do |item|
          schedule = if item['id'].present?
                       DataCycleCore::Schedule.find_or_initialize_by(id: item['id'])
                     else
                       DataCycleCore::Schedule.new
                     end
          schedule.external_source_id = item['external_source_id'] if item['external_source_id'].present?
          schedule.external_key = item['external_key'] if item['external_key'].present?
          schedule.holidays = item['holidays']
          schedule.from_hash(item.with_indifferent_access)
          schedule.thing_id = id
          schedule.relation = relation_name
          schedule.save!
          updated_item_keys << schedule.id
        end

        to_delete = available_items - updated_item_keys

        return if to_delete.empty?

        DataCycleCore::Schedule.where(id: to_delete).destroy_all
      end
    end
  end
end
