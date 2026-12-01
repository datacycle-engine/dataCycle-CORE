# frozen_string_literal: true

module DataCycleCore
  module Feature
    # Configurable text checks backed by ai_lector. Field opt-ins belong to the actual owner,
    # including embedded owners; discovery must not depend on an opt-in on their root.
    class CompliancePixie < Base
      class << self
        # @return [Module] concern included when the feature is enabled
        def controller_module
          DataCycleCore::Feature::ControllerFunctions::CompliancePixie
        end

        # @return [Module] routes drawn inside core's authenticated feature block
        def routes_module
          DataCycleCore::Feature::Routes::CompliancePixie
        end

        # Discovery may traverse a root with no opted-in fields. This is only the backend gate;
        # callers must separately authorize the root, each traversed relation and each field.
        # @return [Boolean]
        def discovery_allowed?(content = nil)
          enabled? && dependencies_allowed?(content)
        end

        # Only explicitly configured string leaves qualify, with their own effective policy.
        # A sibling's :allowed: must never enable this field.
        # @param content [DataCycleCore::Thing] resolved field owner
        # @param key [String] owner-local key, e.g. description or address[description]
        # @return [Boolean]
        def allowed_attribute_key?(content, key)
          definition = definition_for(content, key)
          return false unless definition&.dig('type') == 'string'
          return false unless definition.dig('features', feature_key).is_a?(Hash)

          config = configuration(content, key)
          enabled? && config['allowed'] == true &&
            Array.wrap(config['dependencies']).all? { |dependency| dependency_allowed?(DataCycleCore::Feature[dependency], content) }
        end

        # @return [Array<String>] eligible local keys; embedded owners are discovered separately
        def allowed_attribute_keys(content = nil)
          property_paths(content).filter_map do |path|
            key = key_for_schema_path(path)
            key if allowed_attribute_key?(content, key)
          end
        end

        # @return [Boolean] whether this owner has an eligible field (not its descendants)
        def allowed?(content = nil)
          allowed_attribute_keys(content).present?
        end

        # @return [Boolean] whether this owner has an eligible field
        def available?(content = nil)
          allowed?(content)
        end

        # The check action is independent of editing: imported read-only text may be reviewed.
        # Controllers must also check root/relation/field visibility before reading any value.
        #
        # The opt-in belongs to the field's owner, but the ability is asked about the root and the
        # key path from there, as FieldResolver's class doc explains.
        #
        # @param root [DataCycleCore::Thing] content the field is reached from, the owner itself by default
        # @param attribute_key [String] key from that root, +key+ itself for a root field
        # @return [Boolean]
        def user_can_check?(content, key, user, root: content, attribute_key: key)
          return false if user.blank? || !allowed_attribute_key?(content, key)

          user.can?(:compliance_pixie, DataCycleCore::DataAttribute.new(attribute_key, definition_for(content, key), {}, root, :show))
        end

        # Same locale order and flat/localized merge as AiLector.config_by_type. Invalid or blank
        # prompts stay visible here so the service can report a configuration error, not a clean check.
        # @return [Hash] stable check IDs mapped to their effective localized configuration
        def checks(content, key, locale = I18n.locale)
          configured = configuration(content, key)['checks']
          return {} unless configured.is_a?(Hash)

          configured.transform_values do |check|
            next check unless check.is_a?(Hash)

            locales = [locale.presence&.to_sym, I18n.locale, *I18n.available_locales].compact
            selected = locales.intersection(check.keys.map(&:to_sym)).first
            next check if selected.nil?
            next check[selected] unless check[selected].is_a?(Hash)

            check[selected].reverse_merge(check.except(*I18n.available_locales.map(&:to_s)))
          end
        end

        # The checks a field offers: #checks without malformed entries, each with the title and
        # icon every surface shows (the check id and fa-search when the configuration names none).
        # @return [Hash{String => Hash}]
        def offered_checks(content, key, locale = I18n.locale)
          checks(content, key, locale).each_with_object({}) do |(id, check), offered|
            next unless check.is_a?(::Hash)

            offered[id] = check.merge('title' => check['title'].presence || id, 'icon' => check['icon'].presence || 'fa-search')
          end
        end

        # @return [Hash, nil] the check +id+ as #offered_checks gives it, nil where the field lacks it
        def offered_check(content, key, id, locale = I18n.locale)
          offered_checks(content, key, locale)[id]
        end

        # Whether +id+ is configured here at all, malformed or not: a request naming it is no
        # wrong request, even where no field offers it.
        # @return [Boolean]
        def known_check?(content, key, id, locale = I18n.locale)
          checks(content, key, locale).key?(id)
        end

        # A relation's blocks in one content locale, in their stored order. Discovery indexes
        # blocks by this list, and apply hands it to set_embedded, which deletes every block it is
        # not given, so both must read the same list.
        # @return [Array<DataCycleCore::Thing>]
        def embedded_blocks(owner, name, definition, locale)
          return [] unless owner.persisted?

          I18n.with_locale(locale) { owner.load_embedded_objects(name, nil, !definition['translated'], [locale]).to_a }
        end

        # Base's no-key aggregate remains unchanged. A field lookup restricts its existing merge
        # to the exact local property path; leaf-name matching would merge address[description]
        # with a different description on the same owner.
        # @return [Array] key for Base.configuration's existing cache and merge
        def memoize_key(content, key = nil)
          return super if key.nil?

          [feature_path, 'configuration', content.try(:schema), property_paths(content).select { |path| key_for_schema_path(path) == key }]
        end

        private

        # Not Content#collect_properties: its flatten(1) merges a nested path into its parent's,
        # e.g. ["address", "address", "properties", "description"].
        def property_paths(content)
          collect_local_paths(content.try(:schema))
        end

        def collect_local_paths(definition, parents = [])
          (definition&.dig('properties') || {}).flat_map do |name, property|
            path = parents + [name]
            [path, *collect_local_paths(property, path + ['properties'])]
          end
        end

        # A schema path names each property followed by its 'properties':
        # ['address', 'properties', 'description'] -> "address[description]".
        def key_for_schema_path(path)
          Array.wrap(path).each_slice(2).map(&:first).attribute_key_from_path
        end

        def definition_for(content, key)
          path = property_paths(content).find { |candidate| key_for_schema_path(candidate) == key }
          content.schema.dig('properties', *path) if path
        end
      end
    end
  end
end
