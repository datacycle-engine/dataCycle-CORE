# frozen_string_literal: true

module DataCycleCore
  # Flat JSON-LD (#50623): instead of rendering a linked thing or concept inline, a partial writes
  # {"@id" => "<uuid>"} and records the node, so the export renders it once at the top level of @graph.
  #
  # The mode is the presence of the collector, which only JsonLdNodeRenderer passes. Deriving it from
  # the include list does not work: partials rewrite that list on the way down, and a live request
  # could then ask for a mode that has no collector to hoist anything into.
  module FlatGraphHelper
    # Nil-checked rather than present?: a collector that has recorded nothing is still flat mode.
    #
    # @return [Boolean] whether this render writes references instead of nested nodes
    def flat_graph?
      !@graph_references.nil?
    end

    # Records the node and returns the reference that stands in for it.
    #
    # @param item [DataCycleCore::Thing, DataCycleCore::Concept, DataCycleCore::ConceptScheme]
    # @return [Hash, nil] the reference, e.g. {"@id" => "bf3e1c40-..."}; nil for a missing item, which
    #   an orphaned concept's ancestors can be
    def graph_node_reference(item)
      return if item.nil?

      @graph_references.add(item)

      { '@id' => item.id }
    end

    # The list form, for a call site that already knows the node type: it can pluck the ids off a
    # relation instead of loading rows a {"@id"} never reads.
    #
    # @param bucket [Symbol] :things, :concepts or :schemes
    # @param ids [Array<String>]
    # @return [Array<Hash>] one {"@id" => "..."} per id, in the order given
    def graph_node_references(bucket, ids)
      @graph_references.add_ids(bucket, ids)

      ids.map { |id| { '@id' => id } }
    end
  end
end
