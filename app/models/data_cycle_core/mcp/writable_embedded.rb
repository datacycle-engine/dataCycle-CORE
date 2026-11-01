# frozen_string_literal: true

module DataCycleCore
  module Mcp
    # The nested counterpart of Mcp::WritableAttributes: filters the items of every embedded attribute
    # the same way Mcp::ContentWriter filters the top level. An embedded value passed over MCP
    # otherwise reaches the nested set_data_hash with whatever keys the client sent, and that pass
    # slices only to the embedded template's schema, not to the user's editor rights -- so a user
    # could set an embedded's internal or read-only attribute that the form never offers (Redmine
    # #52726). Dropped keys are reported under a dotted path (`potential_action.0.external_key`) so
    # the client hears about them exactly as about a dropped top-level attribute.
    class WritableEmbedded
      # @param user [DataCycleCore::User] whose editor rights narrow every item, as in WritableAttributes
      # @param creating [Boolean] a newly created parent's embedded are new too, so an id among them
      #   addresses nothing of this content: it is dropped rather than handed to the write path.
      def initialize(user:, creating:)
        @user = user
        @creating = creating
      end

      # @param attributes [Hash] the top-level attributes, already sliced to the writable ones
      # @param content [DataCycleCore::Thing] what they are written to, the template thing on create
      # @return [Array(Hash, Array<String>)] the filtered attributes and the dropped dotted paths
      def partition(attributes, content)
        partition_embedded_values(attributes, content, nil)
      end

      private

      # The attributes of one level, the top level or an embedded item, with the items of every
      # embedded value filtered by #partition_item.
      #
      # Only an array is read as items. Any other embedded value but nil, which clears the
      # attribute, is dropped whole: a create (DataHashService.create_internal_object) reads a hash
      # as indexed items ({ '0' => item }) and would write every key of them unfiltered, and an
      # update would fail on one in Content::DataHash#set_embedded.
      #
      # @param attributes [Hash] attributes the user may write on content
      # @param path [String, nil] the dotted path of the level, nil at the top level
      # @return [Array(Hash, Array<String>)] the filtered attributes and the dropped dotted paths
      def partition_embedded_values(attributes, content, path)
        dropped = []

        kept = attributes.each_with_object({}) do |(key, value), result|
          definition = content.properties_for(key)
          key_path = [path, key].compact.join('.')

          if DataCycleCore::Content::Content::EMBEDDED_PROPERTY_TYPES.exclude?(definition&.dig('type')) || value.nil?
            result[key] = value
          elsif value.is_a?(::Array)
            result[key] = value.each_with_index.map do |item, index|
              item_kept, item_dropped = partition_item(item, definition['template_name'], "#{key_path}.#{index}")
              dropped.concat(item_dropped)
              item_kept
            end
          else
            dropped << key_path
          end
        end

        [kept, dropped]
      end

      # One embedded item: keeps its reference keys (id, template_name) and the attributes the user
      # may write on that embedded template, recursing into further embedded. id and template_name
      # are not attributes -- id addresses the item, template_name picks the template of a
      # multi-template slot -- so neither is filtered, except that a create drops any id (see
      # #initialize).
      #
      # @return [Array(Hash, Array<String>)] the filtered item and the dropped dotted paths
      def partition_item(item, slot_template_name, path)
        return [item, []] unless item.is_a?(::Hash)

        item = item.stringify_keys
        attributes = item.except('id', 'template_name')
        kept = item.slice('id', 'template_name')
        dropped = []

        if @creating && kept.key?('id')
          dropped << "#{path}.id"
          kept.delete('id')
        end

        template_name = slot_template_name.is_a?(::Array) ? item['template_name'] : slot_template_name
        embedded = template_thing(template_name)

        if embedded.nil?
          # the template cannot be resolved (a multi-template item without a valid template_name), so
          # the writable set is unknown: keep only the reference and report every attribute.
          return [kept, dropped + attributes.keys.map { |k| "#{path}.#{k}" }]
        end

        writable = DataCycleCore::Mcp::WritableAttributes.new(embedded, user: @user).names
        dropped.concat((attributes.keys - writable).map { |k| "#{path}.#{k}" })
        values_kept, values_dropped = partition_embedded_values(attributes.slice(*writable), embedded, path)

        [kept.merge(values_kept), dropped + values_dropped]
      end

      # An unpersisted thing of the embedded template, or nil when the name resolves to none.
      def template_thing(template_name)
        return if template_name.blank?

        DataCycleCore::Thing.new(template_name:)
      rescue ActiveModel::MissingAttributeError
        nil
      end
    end
  end
end
