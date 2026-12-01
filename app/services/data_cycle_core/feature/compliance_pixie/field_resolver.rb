# frozen_string_literal: true

module DataCycleCore
  module Feature
    class CompliancePixie < Base
      # Finds and resolves the compliancePixie's fields below one root, for one user and locale.
      #
      # Both directions walk only schema-declared embedded relations and re-load every block from
      # its parent, so a descriptor naming another content's block, a linked content or a block of
      # a sibling relation fails as invalid_field instead of resolving to that record. Every step
      # applies the viewer's attribute visibility, the field's own opt-in and the :compliance_pixie
      # ability; the caller has already authorized the root itself (show, or create when unsaved).
      #
      # Permissions are asked in the shape the detail page and the edit form use: the root as
      # content, the block as parent and the key path from the root, e.g.
      # additional_information[0][description]. Asking the block about its bare "description"
      # would let a role that hides ['additional_information', 'description'] list it here.
      class FieldResolver
        # One level of the walk: the record owning the attributes, the key prefix leading to it
        # from the root ("" at the root), the descriptor entries and labels so far and the levels
        # above it.
        Level = Data.define(:owner, :prefix, :path, :labels, :parents) do
          # @return [Array<DataCycleCore::Thing>] the root down to this level's owner
          def ancestors
            parents.map(&:owner) + [owner]
          end

          # @param key [String] owner-local key, e.g. description or address[description]
          # @return [String] that key from the root, e.g. additional_information[0][address][description]
          def attribute_key(key)
            return key if prefix.empty?

            [prefix, *key.attribute_path_from_key].attribute_key_from_path
          end
        end

        # @param root [DataCycleCore::Thing] authorized root, persisted or a new template instance
        # @param user [DataCycleCore::User]
        # @param locale [String] content locale being checked
        # @param ui_locale [String, Symbol] locale of labels
        # @param create_scope [String, nil] the new form's creatable scope, asked with :create for an
        #   unsaved root
        def initialize(root:, user:, locale:, ui_locale:, create_scope: nil)
          @root = root
          @user = user
          @locale = locale.to_s
          @ui_locale = ui_locale
          @create_scope = create_scope
        end

        # Every nonempty field of the root the user may check, in display order: the root's own
        # fields first, then each embedded relation's blocks in their stored order. Listing reads
        # stored values only and never calls the model.
        #
        # @return [Array<Field>]
        def discover
          collect(root_level)
        end

        # Resolves a client descriptor back to its field, re-checking every step.
        #
        # @param descriptor [Hash] { 'embedded_path' => [{ 'key' =>, 'id' => | 'template_name' => }], 'key' => }
        # @param explicit_text [Boolean] whether the request carries the text to check; an unsaved
        #   target has no stored value and needs one
        # @return [Field]
        # @raise [RequestError] invalid_request, invalid_field or forbidden
        def resolve(descriptor, explicit_text:)
          key, entries = parse(descriptor)
          level = entries.reduce(root_level) { |current, entry| descend(current, entry) }

          raise RequestError, 'invalid_request' if !explicit_text && (!@root.persisted? || level.path.any? { |entry| entry.key?(:template_name) })
          raise RequestError, 'invalid_field' unless CompliancePixie.allowed_attribute_key?(level.owner, key)
          raise RequestError, 'forbidden' unless checkable?(level, key)

          build(level, key)
        end

        # Resolves a saved field for writing back. A malformed, foreign or unknown path and a field
        # the user cannot see fail the whole request as in #resolve; a readable field whose opt-in
        # or ability has since been revoked answers nil, which apply reports as not_eligible.
        #
        # @param descriptor [Hash] as for #resolve, ids only
        # @return [Field, nil]
        # @raise [RequestError] invalid_request, invalid_field or forbidden
        def resolve_saved(descriptor)
          key, entries = parse(descriptor)
          raise RequestError, 'invalid_request' if entries.any? { |entry| entry.key?(:template_name) }

          level = entries.reduce(root_level) { |current, entry| descend(current, entry) }
          definition = level.owner.properties_for(key.attribute_path_from_key)
          raise RequestError, 'invalid_field' unless definition&.dig('type') == 'string' && key.attribute_path_from_key.attribute_key_from_path == key
          raise RequestError, 'forbidden' unless visible?(level, key, definition)
          return unless CompliancePixie.allowed_attribute_key?(level.owner, key) && checkable?(level, key)

          build(level, key)
        end

        private

        def root_level
          Level.new(owner: @root, prefix: '', path: [], labels: [], parents: [])
        end

        def collect(level)
          owner = level.owner
          fields = CompliancePixie.allowed_attribute_keys(owner).filter_map do |key|
            next unless checkable?(level, key)

            field = build(level, key)
            field if field.raw_value.present?
          end

          owner.embedded_property_names.each do |name|
            definition = owner.properties_for(name)
            next unless visible?(level, name, definition)

            CompliancePixie.embedded_blocks(owner, name, definition, @locale).each_with_index do |block, index|
              next if level.ancestors.any? { |ancestor| ancestor.id == block.id }

              fields.concat(collect(child_level(level, name, definition, block, index, { key: name, id: block.id })))
            end
          end

          fields
        end

        def descend(level, entry)
          owner = level.owner
          definition = owner.properties_for(entry[:key])
          raise RequestError, 'invalid_field' unless definition&.dig('type') == 'embedded'
          raise RequestError, 'forbidden' unless visible?(level, entry[:key], definition)

          blocks = CompliancePixie.embedded_blocks(owner, entry[:key], definition, @locale)

          if entry.key?(:id)
            raise RequestError, 'invalid_field' unless owner.persisted?

            index = blocks.index { |candidate| candidate.id == entry[:id] }
            raise RequestError, 'invalid_field' if index.nil? || level.ancestors.any? { |ancestor| ancestor.id == entry[:id] }

            return child_level(level, entry[:key], definition, blocks[index], index, entry)
          end

          raise RequestError, 'invalid_field' unless Array.wrap(definition['template_name']).include?(entry[:template_name])
          raise RequestError, 'forbidden' unless editor_allowed?(level, entry[:key], definition)

          child_level(level, entry[:key], definition, DataCycleCore::Thing.new(template_name: entry[:template_name]), blocks.size, entry)
        end

        def child_level(level, name, definition, block, index, entry)
          Level.new(
            owner: block,
            prefix: "#{level.attribute_key(name)}[#{index}]",
            path: level.path + [entry],
            labels: level.labels + ["#{attribute_label(level.owner, name, definition)} #{index + 1}"],
            parents: level.parents + [level]
          )
        end

        def build(level, key)
          definition = level.owner.properties_for(key.attribute_path_from_key)

          Field.new(
            root: @root,
            owner: level.owner,
            embedded_path: level.path,
            key:,
            definition:,
            locale: @locale,
            labels: level.labels + [attribute_label(level.owner, key, definition)],
            editable: editable?(level, key, definition),
            source_system: source_system(level.ancestors)
          )
        end

        # Strict wire shape, checked before anything is looked up: a numeric index or a non-UUID id
        # is invalid_request here. A positional form key ("thing[datahash][description]") passes
        # as a string and fails later as invalid_field, once its owner has no such attribute.
        def parse(descriptor)
          descriptor = RequestError.request_hash(descriptor)
          key = descriptor[:key]
          entries = descriptor.fetch(:embedded_path, [])
          raise RequestError, 'invalid_request' unless key.is_a?(::String) && key.present? && entries.is_a?(::Array)

          [key, entries.map { |entry| parse_entry(entry) }]
        end

        def parse_entry(entry)
          entry = RequestError.request_hash(entry)
          raise RequestError, 'invalid_request' unless entry[:key].is_a?(::String) && entry[:key].present?
          raise RequestError, 'invalid_request' unless entry.key?(:id) ^ entry.key?(:template_name)
          return { key: entry[:key], id: entry[:id].downcase } if entry[:id].is_a?(::String) && entry[:id].uuid?
          return { key: entry[:key], template_name: entry[:template_name] } if entry[:template_name].is_a?(::String) && entry[:template_name].present?

          raise RequestError, 'invalid_request'
        end

        def checkable?(level, key)
          definition = level.owner.properties_for(key.attribute_path_from_key)

          CompliancePixie.user_can_check?(level.owner, key, @user, root: @root, attribute_key: level.attribute_key(key)) &&
            visible?(level, key, definition)
        end

        # The detail page only reaches address[description] through the address object's own
        # viewer, so each enclosing object has to be visible as well as the leaf.
        def visible?(level, key, definition)
          enclosing_paths(key).all? { |path| viewer_allowed?(level, path.attribute_key_from_path, level.owner.properties_for(path)) } &&
            viewer_allowed?(level, key, definition)
        end

        # The objects a key sits in: [["address"]] for address[street_address], [] for description.
        def enclosing_paths(key)
          parts = key.attribute_path_from_key
          parts[0...-1].each_index.map { |index| parts[0..index] }
        end

        def viewer_allowed?(level, key, definition)
          DataCycleCore::DataAttributeOptions.new(
            key: level.attribute_key(key),
            definition:,
            parameters: { options: {}, parent: embedded_parent(level) }.compact,
            content: @root,
            user: @user,
            context: :viewer,
            scope: :show
          ).attribute_allowed?
        end

        def editor_allowed?(level, key, definition)
          CompliancePixie.editor_attribute_allowed?(
            key: level.attribute_key(key),
            definition:,
            content: @root,
            user: @user,
            options: { edit_scope: 'edit' },
            parent: embedded_parent(level)
          )
        end

        def embedded_parent(level)
          level.owner unless level.owner.equal?(@root)
        end

        # A field is only as writable as what it sits in: a block inside a disabled relation, or a
        # text inside a read-only object (the edit form renders all of address read-only), stays
        # read-only even where its own attribute would be editable.
        def editable?(level, key, definition)
          return false if @root.persisted? ? @user.cannot?(:update, @root) : @user.cannot?(:create, @root, @create_scope)

          level.parents.zip(level.path).all? { |parent, entry| editor_allowed?(parent, entry[:key], parent.owner.properties_for(entry[:key])) } &&
            enclosing_paths(key).all? { |path| editor_allowed?(level, path.attribute_key_from_path, level.owner.properties_for(path)) } &&
            editor_allowed?(level, key, definition)
        end

        # The import an editor has to fix a read-only text in: the nearest record on the path,
        # starting at the owner, that came from an external system.
        def source_system(ancestors)
          source = ancestors.reverse_each.lazy.filter_map(&:external_source).first

          { name: source.name } if source
        end

        # In the UI language, while a translatable attribute's suffix names the checked
        # translation, as in the edit form: "Beschreibungsblock (en)". human_attribute_name takes
        # that suffix from I18n.locale, which in the listing and check requests is the UI default.
        def attribute_label(owner, key, definition)
          I18n.with_locale(@locale) do
            DataCycleCore::Thing.human_attribute_name(key.attribute_name_from_key, base: owner, definition:, locale: @ui_locale)
          end
        end
      end
    end
  end
end
