# frozen_string_literal: true

module DataCycleCore
  module ApiRenderer
    # Collects what one flat render replaced with a reference, and owns the list of node types the flat
    # @graph can hold (see FlatGraphHelper). JsonLdExportHelper drives its worklist off it and caches it
    # beside the rendered string, because a cache hit renders nothing and would otherwise cut the walk
    # short without saying so.
    #
    # One instance per render_to_string call - ActionController::Renderer builds a controller per call,
    # so nothing here needs a lock.
    class GraphReferences
      # Raised for an item no export wave can render, e.g. a DataCycleCore::Asset: a reference nothing
      # resolves would leave the published document pointing at a node it does not contain.
      class UnsupportedNode < StandardError; end

      # The node types a flat @graph can hold: the model an id resolves through and the partial that
      # renders it. JsonLdExportHelper walks these buckets and JsonLdNodeRenderer renders them, so a
      # fourth node type is one entry here.
      NodeType = Data.define(:model_name, :template) do
        # Named rather than referenced, so a .rake file can require the renderer before Rails has booted.
        #
        # @return [Class] the model a bucket of ids resolves through
        def model = model_name.constantize
      end
      NODE_TYPES = {
        things: NodeType.new(model_name: 'DataCycleCore::Thing', template: 'data_cycle_core/api/v4/api_base/_content_details'),
        concepts: NodeType.new(model_name: 'DataCycleCore::Concept', template: 'data_cycle_core/api/v4/api_base/_classification'),
        schemes: NodeType.new(model_name: 'DataCycleCore::ConceptScheme', template: 'data_cycle_core/api/v4/api_base/_classification_tree')
      }.freeze

      # @return [Hash{Symbol => Array}] one empty list per bucket, the shape a walk collects into
      def self.empty_buckets = NODE_TYPES.keys.index_with { [] }

      # An is_a? scan, not a lookup by class: Thing's inheritance column makes a loaded thing a
      # DataCycleCore::Thing::Poi, and memoising the classes would go stale on every Zeitwerk reload.
      #
      # @return [Symbol, nil] the bucket the item belongs in
      def self.bucket_for(item)
        NODE_TYPES.find { |_, type| item.is_a?(type.model) }&.first
      end

      def initialize
        @ids = NODE_TYPES.keys.index_with { Set.new }
      end

      # Records a node the render replaced with a reference.
      #
      # @param item [DataCycleCore::Thing, DataCycleCore::Concept, DataCycleCore::ConceptScheme]
      # @raise [UnsupportedNode] for a type no wave renders
      # @return [void]
      def add(item)
        bucket = self.class.bucket_for(item)
        raise UnsupportedNode, "#{item.class.name} cannot stand on its own as a flat @graph node" if bucket.nil?

        @ids[bucket] << item.id
      end

      # Records ids whose node type the call site already knows (see
      # FlatGraphHelper#graph_node_references).
      #
      # @param bucket [Symbol] :things, :concepts or :schemes
      # @param ids [Array<String>]
      # @raise [UnsupportedNode] for a bucket no wave renders
      # @return [void]
      def add_ids(bucket, ids)
        raise UnsupportedNode, "#{bucket.inspect} is not a flat @graph node type" unless @ids.key?(bucket)

        @ids[bucket].merge(ids)
      end

      # @return [Hash{Symbol => Array<String>}] the collected ids per bucket, each id once
      def to_h = @ids.transform_values(&:to_a)
    end
  end
end
