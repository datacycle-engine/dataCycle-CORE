# frozen_string_literal: true

module DataCycleCore
  module Content
    # Which ids an embedded slot may carry: #set_embedded resolves and links them, so this gate is
    # all that keeps a save on one content from reaching another (Redmine #52726).
    module EmbeddedReferenceGuard
      private

      # Gate on the ids an embedded slot carries, before #set_embedded resolves any of them. Without
      # it the ids run straight into Thing.find_by and ContentContent: a save writes over the content
      # an id names, links it, and the next save dropping it from the slot destroys it -- reachable
      # by a user with :update on this content alone, through update_content or a crafted editor POST.
      #
      # An id this content already embeds under the attribute is its own (the editor round-trips
      # exactly those); a computed attribute still only links such a block when another content holds
      # it (#link_only_embedded_ids). Any other id is linked, and written where the item carries
      # attributes, only when that reaches no other content's data:
      #
      # - an id naming no content, which the save creates the block under -- what a version restore
      #   sends for a block replaced or removed since (Restorable#restore_version);
      # - an embedded block no other content holds, such as one the APIv4 push creates right before
      #   it links it;
      # - a block meant to be shared (#adoptable_embedded?).
      #
      # A bare link counts as much as a write: the linked block is this content's own on the next
      # save, which may then write it. An entity is never taken up -- this content dropping it again
      # would destroy it.
      #
      # A refusal raises, which rolls the whole save back, nested blocks included. The API and the MCP
      # tools answer it with a 400 that names the id; the editor answers with a bare 400 JSON rather
      # than a flash (ErrorHandler#bad_request_api_error), enough for an id no form of it sends.
      #
      # @raise [DataCycleCore::Error::Api::BadRequestError]
      def assert_embedded_references!(field_name, data)
        stored_ids = stored_embedded_ids(data)
        return if stored_ids.blank?

        # the relation rows, not load_embedded_objects: the latter filters by locale, and an item
        # already embedded in another locale is still this content's own, not one to reject.
        own_ids = content_content_a.where(relation_a: field_name).pluck(:content_b_id)
        foreign = stored_ids.values - own_ids
        return if foreign.blank?

        things = DataCycleCore::Thing.where(id: foreign.compact).index_by(&:id)
        held_elsewhere = held_by_other_contents(things.keys)

        Array.wrap(data).each do |item|
          item_id = embedded_item_id(item)
          next if item_id.blank?

          stored_id = stored_ids[item_id]
          next if own_ids.include?(stored_id)

          thing = things[stored_id]
          # an id naming no content, which the save creates the block under
          next if stored_id && thing.nil? && embedded_item_payload?(item)

          reason = if !thing&.embedded?
                     "references '#{item_id}', which is not embedded content"
                   elsif held_elsewhere.include?(stored_id) && !adoptable_embedded?(field_name, thing)
                     "references '#{item_id}', which another content embeds"
                   end
          next if reason.nil?

          raise DataCycleCore::Error::Api::BadRequestError.new([{ parameter_path: field_name, type: 'invalid_embedded_reference', detail: "embedded '#{field_name}' #{reason}" }]), 'API Bad Request Error'
        end
      end

      # The item ids that #set_embedded links without writing the item: in a computed attribute,
      # those of the blocks another content holds. The compute links such a block by its bare id,
      # and from then on the block counts as this content's own, so a value passed for the attribute
      # (#adoptable_embedded? names who passes one) would write over the other content's block.
      #
      # @param field_name [String] the embedded attribute the items are given for
      # @param held_elsewhere_ids [Array<String>] the items' ids that #item_ids_held_by_other_contents
      #   returns
      # @return [Array<String>] item ids as the items spell them
      def link_only_embedded_ids(field_name, held_elsewhere_ids)
        return [] if computed_property_names.exclude?(field_name)

        held_elsewhere_ids
      end

      # The item ids of data whose blocks another content holds as well.
      #
      # @return [Array<String>] item ids as data spells them
      def item_ids_held_by_other_contents(data)
        stored_ids = stored_embedded_ids(data)
        held_elsewhere = held_by_other_contents(stored_ids.values)
        stored_ids.filter_map { |item_id, stored_id| item_id if held_elsewhere.include?(stored_id) }
      end

      # Each item id of data in the spelling the id column stores (Thing.stored_id), keyed by the
      # spelling of data: an upper-case spelling of another content's id names that content, not one
      # the save would create.
      #
      # @return [Hash{String => String, nil}]
      def stored_embedded_ids(data)
        Array.wrap(data).filter_map { |item| embedded_item_id(item).presence }.uniq
          .index_with { |item_id| DataCycleCore::Thing.stored_id(item_id) }
      end

      # The ids among ids that another content embeds or links as well.
      #
      # @param ids [Array<String, nil>] content ids in the spelling the id column stores
      # @return [Array<String>]
      def held_by_other_contents(ids)
        DataCycleCore::ContentContent.where(content_b_id: ids.compact).where.not(content_a_id: id).distinct.pluck(:content_b_id)
      end

      # Whether this content may take up an embedded block other contents hold as well:
      #
      # - a block flagged reusable (Feature::ReusableEmbedded), which the editor links with the
      #   fields it rendered;
      # - a block the compute of a computed attribute linked: the compute of every aggregate
      #   attribute (Common#attribute_value_from_first_existing_linked) hands back the bare ids of
      #   the aggregated contents' blocks. Only the compute's own output counts
      #   (Extensions::ComputedValue#computed_output), not a value passed for the attribute --
      #   set_data_hash keeps one, and bulk_update permits what a template sent by the client
      #   declares;
      # - a block of the external system an import writes this content as (webhook_source, which the
      #   APIv4 push sets too), as such a system shares blocks across its contents: dc-sync maps a
      #   source block two parents share to the copy the first parent holds, and Timm4 keys a
      #   download action by its link alone. An editor or MCP write carries no webhook_source.
      #
      # @param field_name [String] the embedded attribute the id is given for
      # @param thing [DataCycleCore::Thing, nil] the content a foreign embedded id names
      def adoptable_embedded?(field_name, thing)
        return false unless thing&.embedded?
        return true if thing.try(:reusable?) || computed_output_links?(field_name, thing.id)

        webhook_source.present? && thing.external_source_id.present? && thing.external_source_id == external_source_id
      end

      def computed_output_links?(field_name, id)
        Array.wrap(computed_output[field_name]).any? { |item| item.is_a?(::Hash) && embedded_item_id(item) == id }
      end
    end
  end
end
