# frozen_string_literal: true

module DataCycleCore
  module Feature
    class CompliancePixie < Base
      # One opted-in string field as discovery, checking and apply address it: the root it was
      # resolved from, the record that owns the attribute (the root itself or an embedded block) and
      # the schema-local key on that owner.
      #
      # Identity is +embedded_path+ + +key+, never a label or a form index: reordering blocks keeps
      # [{ key: 'additional_information', id: <uuid> }] + 'description' pointing at the same text.
      # An unsaved embedded owner carries +template_name+ instead of +id+.
      Field = Data.define(:root, :owner, :embedded_path, :key, :definition, :locale, :labels, :editable, :source_system) do
        # The conflict digest apply compares before writing: nil and "" differ, and no conversion
        # runs before hashing, so a value an importer rewrote with the same visible text still
        # counts as changed.
        #
        # @param locale [String]
        # @param value [String, nil] raw value as stored
        # @return [String] e.g. "sha256:3f0c..."
        def self.digest(locale, value)
          "sha256:#{Digest::SHA256.hexdigest(JSON.generate(['compliance-v1', locale.to_s, value]))}"
        end

        # @return [Boolean] whether every record on the path is saved, i.e. a stored value exists
        def persisted?
          owner.persisted? && embedded_path.none? { |entry| entry.key?(:template_name) }
        end

        # The value as stored in this field's translation, before getter conversion or sanitizing;
        # a field without a row for +locale+ reads nil rather than another translation's text.
        #
        # @return [String, nil]
        def raw_value
          return unless persisted?

          value = key.attribute_path_from_key.reduce(storage_for(key.attribute_path_from_key.first)) do |store, part|
            store[part] if store.is_a?(::Hash)
          end
          value if value.is_a?(::String)
        end

        # @return [String, nil] digest of #raw_value, nil for an unsaved target
        def saved_value_digest
          self.class.digest(locale, raw_value) if persisted?
        end

        # @return [String] rich_text or plain_text, the editor the review modal offers
        def editor_kind
          definition.dig('ui', 'edit', 'type') == 'text_editor' ? 'rich_text' : 'plain_text'
        end

        # @return [String, nil] the text_editor's data-size, which decides the allowed tags
        def editor_size
          DataCycleCore::MasterData::DataConverter.get_sanitization_mode(definition) if editor_kind == 'rich_text'
        end

        # @return [Hash] the wire descriptor clients send back, e.g. { embedded_path: [], key: 'description' }
        def descriptor
          { embedded_path:, key: }
        end

        # @return [String] presentation only, e.g. "Ergänzende Information 1 › Text"
        def label
          labels.join(' › ')
        end

        private

        # The jsonb store Content#json_storage_location names; a real column (external_key, slug)
        # holds no checkable text, so it has none.
        def storage_for(property_name)
          top = owner.properties_for(property_name)
          location = owner.json_storage_location(property_name, top) if top

          return owner.metadata if location == 'value'
          return unless location == 'translated_value'

          owner.translations.find { |translation| translation.locale.to_s == locale.to_s }&.content
        end
      end
    end
  end
end
