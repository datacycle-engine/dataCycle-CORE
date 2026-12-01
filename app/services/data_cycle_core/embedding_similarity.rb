# frozen_string_literal: true

module DataCycleCore
  # #49844: the source vector of a semantic similarity query, plus the SQL both consumers of it
  # need - Filter::Common::Embedding#similar_to and Sortable::Semantic#sort_similarity_semantic.
  # Filter and sort are separate calls, so resolving the vector, pinning the vector space and
  # building the distance expression live here once rather than in both.
  #
  # A vector space is identified by external_system_id AND dimensions: several models coexist as
  # one embeddings row each (index_embeddings_on_thing_and_external_system is unique on
  # (thing_id, external_system_id)), and a distance between two of them is meaningless - pgvector
  # would raise on mismatched dimensions and answer nonsense on matching ones. Both columns are
  # therefore pinned in every statement this class emits.
  #
  # Where the source vector comes from, and which space it is compared in, is SourceResolution.
  #
  # @see DataCycleCore::Filter::Common::Embedding
  # @see DataCycleCore::Filter::Sortable::Semantic
  class EmbeddingSimilarity
    include SourceResolution

    SORT_JOIN_ALIAS = 'similarity_embeddings'
    # How many nearest neighbours the top-k subquery asks the vector index for, unless a project
    # sets :similar_to_limit: under :embedding:. Everything the surrounding query then removes -
    # permissions, classifications, geo - is removed from these, so a smaller value silently
    # shortens filtered results.
    DEFAULT_LIMIT = 1000
    # pgvector cannot build an hnsw index past this, so a longer vector could only ever be
    # compared by a sequential scan - it is rejected rather than served slowly.
    MAX_DIMENSIONS = DataCycleCore::Embedding::MAX_HNSW_DIMENSIONS
    NEAREST_ALIAS = 'nearest'
    # The cosine distance below which two images count as one (#47880): what the PixieLens-era
    # duplicate check used, and what a space without a calibrated value of its own keeps.
    DEFAULT_DUPLICATE_MAX_DISTANCE = 0.1

    attr_reader :vector, :dimensions, :external_system, :source_thing_id, :max_distance, :min_distance, :limit

    class << self
      # Builds the similarity source from a filter value: nil while the feature is disabled or the
      # value names no source, and an instance that is not #resolvable? for a source that cannot
      # become a vector.
      #
      # @param value [Hash] 'thing' (uuid) | 'query' (freetext) | 'vector' (Array<Numeric>), plus
      #   optional 'external_system' (uuid, identifier or name), 'max_distance', 'min_distance' and
      #   'limit', keyed as .normalized_value reads them. Anything that is not a Hash is not a
      #   source - sort=similarity.semantic(Burg) arrives as the String 'Burg' - and answers nil.
      # @return [EmbeddingSimilarity, nil]
      def build(value)
        return unless feature&.enabled?

        value = normalized_value(value)
        return if value.blank?

        new(value)
      end

      # The keys of a filter value as the query reads them, through underscore_blanks: the camelCase
      # the API contract validates (externalSystem, maxDistance) and the snake_case a stored filter
      # parameter carries are one set of keys. Whoever checks a value before it runs
      # (StoredFilterExtensions::SimilaritySources) reads it through this as well: `Thing` and
      # ` thing` are the source `thing` here, so a check reading the key literally would pass a
      # source the query then uses.
      #
      # @param value [Object] a filter value
      # @return [Hash, nil] nil for anything that is not a Hash
      def normalized_value(value)
        return unless value.respond_to?(:to_hash)

        value.to_hash.transform_keys { |k| k.to_s.underscore_blanks }
      end

      # @return [Class, nil] the embedding feature, nil where the plugin gem is not installed
      def feature
        DataCycleCore::Feature['Embedding']
      end

      # The embedding feature's configuration, for a project's :similar_to_limit:.
      # @return [Hash]
      def configuration
        feature&.configuration || {}
      end

      # Up to which distance two vectors of a space are one picture (#47880). Where a duplicate
      # ends depends on the model - CLIP and gemini-embedding-2 spread distances differently - so
      # the value is the space's own (default_options.duplicate_max_distance), calibrated with
      # datacycle:feature:embedding:distance_report. The duplicate check reports below it, and
      # "Ähnliche Bilder" starts above it: one value, read from both sides.
      #
      # @param external_system [DataCycleCore::ExternalSystem, nil]
      # @return [Float]
      def duplicate_max_distance(external_system)
        Float(external_system.try(:default_options).to_h['duplicate_max_distance'], exception: false) || DEFAULT_DUPLICATE_MAX_DISTANCE
      end

      # Up to which distance an image still counts as similar, nil for no bound: the N nearest
      # beyond the duplicates, however far.
      #
      # @param external_system [DataCycleCore::ExternalSystem, nil]
      # @return [Float, nil]
      def similar_max_distance(external_system)
        Float(external_system.try(:default_options).to_h['similar_max_distance'], exception: false)
      end

      # Up to which distance an image still answers a search term, nil for no bound. A term lies
      # further from every image than an image from a similar one - in gemini-embedding-2's image
      # space the matching images of a term lie 0.57-0.63 from it, the median image 0.68 - so it has
      # a bound of its own: the dashboard filter "Bilder zu" lists the images within it.
      #
      # @param external_system [DataCycleCore::ExternalSystem, nil]
      # @return [Float, nil]
      def query_max_distance(external_system)
        Float(external_system.try(:default_options).to_h['query_max_distance'], exception: false)
      end

      # The cosine similarity in percent: the score the duplicate check reports for an image within
      # duplicate_max_distance, and the one a system_admin sees under a similar image (#47880).
      #
      # @param distance [Float] cosine distance
      # @return [Integer]
      def score(distance)
        ((1.0 - distance) * 100).round
      end
    end

    # @param value [Hash] see .build; a caller that needs the source whether or not the feature is
    #   enabled - the duplicate check reads stored vectors - may build one directly
    def initialize(value)
      @max_distance = Float(value['max_distance'], exception: false)
      @min_distance = Float(value['min_distance'], exception: false)
      @limit = sanitized_limit(value['limit'])
      resolve_source(value)
      @dimensions = @vector&.size
    end

    # @return [String, nil]
    def external_system_id
      external_system&.id
    end

    # Whether this source can be compared against anything: false for a content without a vector,
    # a freetext term the provider could not embed, an unknown external system and a vector that
    # is not a list of numbers.
    # @return [Boolean]
    def resolvable?
      vector.present? && external_system_id.present?
    end

    # The neighbours of the source vector, as a top-k subquery over the embeddings table.
    #
    # Formulated as ORDER BY + LIMIT rather than as a plain distance predicate because an HNSW
    # index answers "the n nearest", not "all within x": a bare `WHERE distance <= 0.2` scans the
    # table sequentially. The same reason the cast is repeated verbatim from the index definition
    # (see dc:embeddings:create_vector_indexes) - a differently spelled expression is a different
    # index key and is not used.
    #
    # The distance bound applies to the k nearest rather than inside the scan. Inside, an
    # iterative scan (hnsw.iterative_scan) would keep walking the graph for rows the bound then
    # discards, up to hnsw.max_scan_tuples, whenever fewer than k rows lie within it; outside, the
    # answer is the same set - the k nearest that are close enough. Postgres pushes no outer
    # predicate below a LIMIT, so the subquery needs no MATERIALIZED to stay a top-k scan.
    #
    # Contents without a row in this vector space do not appear at all. Listing them after the
    # matches would mean ordering the whole table and would make the index pointless.
    #
    # @return [String] sanitized SQL
    def nearest_thing_ids_sql
      sanitize("SELECT #{NEAREST_ALIAS}.thing_id FROM (#{nearest_sql}) #{NEAREST_ALIAS}#{distance_bounds_sql}")
    end

    # @return [Arel::Nodes::SqlLiteral] #nearest_thing_ids_sql as a node, for `things.id IN (…)`
    def nearest_thing_ids
      Arel.sql(nearest_thing_ids_sql)
    end

    # The same neighbours with their distance, nearest first - for a caller that scores them, as the
    # duplicate check does, rather than filtering contents by them.
    #
    # @return [Array<Array(String, Float)>] thing id and cosine distance; none for a source that is
    #   not #resolvable?
    def neighbour_distances
      return [] unless resolvable?

      DataCycleCore::Embedding.connection.select_rows(
        sanitize("SELECT #{NEAREST_ALIAS}.thing_id, #{NEAREST_ALIAS}.distance FROM (#{nearest_sql}) #{NEAREST_ALIAS}#{distance_bounds_sql} ORDER BY #{NEAREST_ALIAS}.distance")
      ).map { |thing_id, distance| [thing_id, distance.to_f] }
    end

    # The distance of each of +contents+ to the source, for a caller that has narrowed the
    # candidates down already, as the duplicate check of #47886 does by radius or schedule.
    #
    # No top-k scan and no LIMIT: #neighbour_distances takes the nearest 1,000 of the whole space
    # first, and in a text space with 1,953 charging stations a duplicate can lie behind 1,000 of
    # them. Comparing the few contents named here costs one distance each instead. They are sorted
    # once fetched: ordered by distance, the statement is one the space's HNSW index can answer, with
    # no more rows than its scan reaches.
    #
    # @param contents [ActiveRecord::Relation] things to compare, e.g. those within 250 m
    # @return [Array<Array(String, Float)>] thing id and cosine distance within the bounds, nearest
    #   first; none for a source that is not #resolvable?
    def distances_among(contents)
      return [] unless resolvable?

      distance = Arel.sql(sanitize(distance_expression(table)))
      conditions = [comparable_rows_sql, *distance_bounds(distance_expression(table))].join(' AND ')

      DataCycleCore::Embedding
        .where(Arel.sql(sanitize(conditions)))
        .where(thing_id: contents.select(:id))
        .pluck(:thing_id, distance)
        .map { |thing_id, value| [thing_id, value.to_f] }
        .sort_by(&:last)
    end

    # LEFT OUTER JOIN of the same vector space for the sort. Its own join because
    # Sortable#query_without_order drops the filter's joins before every sort.
    # @return [String] sanitized SQL
    def sort_join_sql
      sanitize("LEFT OUTER JOIN #{table} #{SORT_JOIN_ALIAS} ON #{SORT_JOIN_ALIAS}.thing_id = things.id AND #{space_predicate(SORT_JOIN_ALIAS)}")
    end

    # @return [String] sanitized cosine distance expression, for ORDER BY
    def sort_order_string
      sanitize(distance_expression(SORT_JOIN_ALIAS))
    end

    private

    def table
      'embeddings'
    end

    # @return [String] unsanitized: the top-k scan over this space, with each row's distance
    def nearest_sql
      "SELECT #{table}.thing_id, #{distance_expression(table)} AS distance FROM #{table} " \
        "WHERE #{comparable_rows_sql} ORDER BY #{distance_expression(table)} LIMIT :limit"
    end

    # The rows a source is compared with, by #nearest_sql and #distances_among alike: this space's
    # vectors, without the source's own.
    #
    # @return [String] unsanitized
    def comparable_rows_sql
      sql = "#{space_predicate} AND #{table}.embedding IS NOT NULL"
      sql << " AND #{table}.thing_id != :source_thing_id" if source_thing_id.present?
      sql
    end

    # @param distance [String] the distance as the statement names it: the top-k subquery's column
    #   or the expression itself
    # @return [Array<String>] unsanitized conditions, none without a bound
    def distance_bounds(distance = "#{NEAREST_ALIAS}.distance")
      bounds = []
      bounds << "#{distance} <= :max_distance" if max_distance.present?
      bounds << "#{distance} >= :min_distance" if min_distance.present?
      bounds
    end

    # @return [String] unsanitized, empty without a bound
    def distance_bounds_sql
      bounds = distance_bounds
      bounds.empty? ? '' : " WHERE #{bounds.join(' AND ')}"
    end

    def space_predicate(relation = table)
      "#{relation}.external_system_id = :external_system_id AND #{relation}.dimensions = :dimensions"
    end

    # Cosine distance (<=>), the operator class the index is built with.
    def distance_expression(relation = table)
      "#{relation}.embedding::vector(:dimensions) <=> :vector::vector(:dimensions)"
    end

    def sanitize(sql)
      ActiveRecord::Base.send(:sanitize_sql_array, [
                                sql,
                                {
                                  external_system_id:,
                                  dimensions:,
                                  vector: vector_literal,
                                  source_thing_id:,
                                  max_distance:,
                                  min_distance:,
                                  limit:
                                }
                              ])
    end

    # The vector passed SourceResolution#sanitized_vector, so it holds finite Floats only.
    def vector_literal
      "[#{vector.join(',')}]"
    end

    # The configured maximum is also the ceiling, not just the default: a stored filter parameter
    # reaches #similar_to without passing the API contract (StoredFilter#apply_single_filter!
    # dispatches filter['t'] with no whitelist), so `limit` - the one value that multiplies the
    # cost of the query - is clamped here rather than validated upstream. A non-numeric value falls
    # back to the maximum and one below 1 is raised to 1, so neither reaches LIMIT.
    # @return [Integer]
    def sanitized_limit(value)
      max = (configuration[:similar_to_limit] || DEFAULT_LIMIT).to_i.clamp(1, nil)
      requested = Integer(value, exception: false) if value.is_a?(::String) || value.is_a?(::Integer)

      requested.nil? ? max : requested.clamp(1, max)
    end

    def configuration
      self.class.configuration
    end
  end
end
