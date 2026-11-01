# frozen_string_literal: true

require 'rake_helpers/json_ld_export_fingerprint'
require 'rake_helpers/json_ld_node_renderer'

# Writes one endpoint's contents as a flat APIv4 JSON-LD document (#50623).
#
# Flat means every thing, concept and scheme stands once in the @graph and is linked by {"@id"}
# everywhere else, so no render hydrates a transitive object graph. Building it therefore cannot follow
# the links while rendering: each node reports what it referenced (ApiRenderer::GraphReferences), and
# this walks those references wave by wave until a wave turns up nothing new.
#
# It lives here rather than in dc_export.rake because a task body cannot be exercised in a test process
# - test_helper.rb leaves lib/tasks out of coverage - and this writes the document DCAT and RCE serve.
class JsonLdExportHelper
  class EndpointNotFound < StandardError; end

  MAX_ATTEMPTS = 4

  # What api_v4_cache_key reads off a record.
  KEY_COLUMNS = ['id', 'updated_at', 'cache_valid_since'].freeze

  # @param endpoint_id_or_slug [String] id or slug of a StoredFilter or WatchList
  # @param locales [String, nil] pipe separated, e.g. 'de|en'; defaults to 'de'
  # @param folder_path [String, nil] pipe separated path under public/uploads/export, e.g. 'rce'
  # @raise [EndpointNotFound]
  # @return [String] the path of the written document, or of the unchanged one that was kept
  def self.export_endpoint(endpoint_id_or_slug:, locales: nil, folder_path: nil)
    new(endpoint_id_or_slug:, locales:, folder_path:).call
  end

  def initialize(endpoint_id_or_slug:, locales: nil, folder_path: nil)
    @locales = (locales.presence || 'de').split('|').map(&:strip)
    @stored_filter = DataCycleCore::StoredFilter.by_id_or_slug(endpoint_id_or_slug).first
    @watch_list = DataCycleCore::WatchList.without_my_selection.by_id_or_slug(endpoint_id_or_slug).first if @stored_filter.nil?
    @endpoint = @stored_filter || @watch_list
    raise EndpointNotFound, "no endpoint for #{endpoint_id_or_slug}" if @endpoint.nil?

    @linked_stored_filter = @endpoint.linked_stored_filter.cached if @endpoint.linked_stored_filter_id.present?
    @directory = export_directory(folder_path)
    @logger = Logger.new(Rails.root.join('log', 'dc_export_jsonld.log'))
    @helpers = DataCycleCore::LocalizationService.view_helpers
  end

  # Writes the document, unless the fingerprint says the last run already wrote this one.
  #
  # @return [String] the path of the written or kept document
  def call
    started_at = Time.zone.now
    thing_ids = endpoint_thing_ids
    # taken before the render: taken after it, the digest would describe content the document does not
    # contain, and the next run would skip a genuinely changed endpoint
    digest = fingerprint.for(thing_ids)

    if unchanged?(digest)
      @logger.info("[SKIPPED][#{@endpoint.id}] unchanged (#{thing_ids.size} things) after #{Time.zone.now - started_at}s")
      reclaim_memory
      return final_path.to_s
    end

    @logger.info("[EXPORTING][#{@endpoint.id}] #{thing_ids.size} things in endpoint - (#{num_workers} Threads)")
    with_retries { write_document(thing_ids, digest) }
    @logger.info("[FINISHED][#{@endpoint.id}] after #{Time.zone.now - started_at}s")
    reclaim_memory

    final_path.to_s
  end

  private

  # `.cached` is what the APIv4 base search uses (FilterConcern#build_search_query): it answers
  # membership from stored_filter_caches where that is enabled and fresh, and falls back to the live
  # query otherwise - so the export returns what the API serves without recomputing the filter.
  #
  # @return [Array<String>] the ids of the endpoint's result set, in the endpoint's own order
  def endpoint_thing_ids
    filter = @stored_filter || DataCycleCore::StoredFilter.new
    filter.language = @locales
    query = filter.cached.apply(watch_list: @watch_list)
    query = query.watch_list_id(@watch_list.id) unless @watch_list.nil?

    ActiveRecord::Base.transaction(joinable: false, requires_new: true) do
      ActiveRecord::Base.connection.exec_query('SET LOCAL statement_timeout = 0;')
      query.query.pluck(:id)
    end
  end

  def unchanged?(digest)
    File.exist?(final_path) && File.exist?(fingerprint_path) && File.read(fingerprint_path).strip == digest
  end

  def fingerprint
    @fingerprint ||= JsonLdExportFingerprint.new(
      endpoint: @endpoint, locales: @locales, watch_list: @watch_list, linked_stored_filter: @linked_stored_filter
    )
  end

  def write_document(thing_ids, digest)
    FileUtils.rm_f(tmp_path)

    written = File.open(tmp_path, 'w') do |file|
      write_prologue(file, thing_ids)
      stream_graph(file, thing_ids)
    end

    File.truncate(tmp_path, File.size(tmp_path) - 1) if written.positive? # remove the last comma
    File.write(tmp_path, ']}', mode: 'a')
    # an atomic rename, so a reader polling the endpoint sees the old document or the new one - this
    # export is the one that gets OOM-killed, and dying mid-write would leave it with neither
    File.rename(tmp_path, final_path)
    File.write(fingerprint_path, digest) # persist for the next run's skip check
  end

  # Writes everything up to and including the opening bracket of @graph.
  def write_prologue(file, thing_ids)
    file.write(document_frame(thing_ids).to_json.delete_suffix('}'))
    file.write(',"@graph":[')
  end

  # The @context and meta, built directly rather than rendered through _context.jb and
  # _pagination_links.jb only to parse the string back.
  #
  # The count is passed, not taken off a relation: total_count would bind all 200k ids into a
  # `WHERE id IN (...)` to recount what thing_ids already holds. One page, it is not paginated.
  def document_frame(thing_ids)
    {
      '@context' => DataCycleCore::ApiRenderer::ThingRendererV4.api_plain_context(@locales),
      'meta' => DataCycleCore::ApiRenderer::ThingRendererV4.api_plain_meta(
        count: thing_ids.size, pages: thing_ids.empty? ? 0 : 1, collection: @watch_list || @stored_filter
      )
    }
  end

  # Wave 0 is the result set in the endpoint's own order; every later wave is what the one before it
  # referenced and has not been written yet, sorted, since a set of references has no order of its own.
  # A node is written once, in the wave that first reached it.
  #
  # @return [Integer] how many nodes were written
  def stream_graph(file, thing_ids)
    pending = DataCycleCore::ApiRenderer::GraphReferences.empty_buckets.merge(things: thing_ids.uniq)
    seen = pending.transform_values { |ids| Set.new(ids) }
    written = 0

    until pending.each_value.all?(&:empty?)
      references = DataCycleCore::ApiRenderer::GraphReferences.empty_buckets

      pending.each do |bucket, ids|
        ids.each_slice(batch_size) do |id_slice|
          written += write_batch(file, bucket, id_slice, references, seen)
          @logger.info("[SLICE][#{@endpoint.id}]: #{written} nodes written")
        end
      end

      pending = references.transform_values(&:sort)
    end

    written
  end

  # Reads a batch through one Redis MGET, renders the misses across the worker pool and appends the
  # nodes in the order the batch names them - one round-trip per batch rather than per node, which was
  # the dominant cost once most nodes were cached.
  #
  # @param references [Hash{Symbol => Array<String>}] collects what this batch newly referenced
  # @param seen [Hash{Symbol => Set<String>}] every id written or already queued, so a reference is
  #   recorded the first time it appears and the worklist holds new nodes rather than every edge
  # @return [Integer] how many nodes this batch wrote
  def write_batch(file, bucket, id_slice, references, seen)
    keys_by_id = cache_keys(bucket, id_slice)
    cached = Rails.cache.read_multi(*keys_by_id.values)
    fresh = render_misses(bucket, keys_by_id.reject { |_, key| cached.key?(key) })
    written = 0

    id_slice.each do |id|
      key = keys_by_id[id]
      node = key && (cached[key] || fresh[key])

      if node.nil?
        # an id whose row is gone has no cache key, so it never reaches the renderer's own [SKIPPED]
        # line and the reference already written for it would dangle unlogged
        @logger.info("[SKIPPED][#{@endpoint.id}] #{bucket.to_s.singularize} #{id} no longer exists")
        next
      end

      file.write(node['json'])
      file.write(',')
      collect_references(node, references, seen)
      written += 1
    end

    Rails.cache.write_multi(fresh.each_pair.to_h, cache_options) unless fresh.empty?
    reclaim_memory if fresh.size.positive?
    written
  end

  def collect_references(node, references, seen)
    node['refs'].each do |bucket, ids|
      ids.each { |id| references[bucket.to_sym] << id if seen[bucket.to_sym].add?(id) }
    end
  end

  # Selects the three columns api_v4_cache_key reads instead of whole rows: a `things` row carries
  # 50-200KB of jsonb a key never looks at. Intersected, since only things have a cache_valid_since.
  #
  # The keys carry a namespace and the node shape, because the value here is the {json, refs} envelope
  # while every view caching through api_v4_cache_key stores a bare rendered node under the same key.
  #
  # The linked stored filter enters with its updated_at, not by id alone: it decides which linked things
  # a node references, so an edit to it has to miss the cache, or the rerun the fingerprint correctly
  # triggers would rewrite the previous document.
  #
  # @return [Hash{String => String}] cache key per id, for the ids that still have a row
  def cache_keys(bucket, id_slice)
    linked_stored_filter_key = "#{@linked_stored_filter.id}_#{@linked_stored_filter.updated_at&.iso8601(3)}" if bucket == :things && @linked_stored_filter.present?

    model = node_renderer.model_for(bucket)

    model.where(id: id_slice).select(model.column_names & KEY_COLUMNS).to_h do |item|
      [item.id, "jsonld_node/#{JsonLdNodeRenderer::NODE_SHAPE}/#{@helpers.api_v4_cache_key(item, @locales, JsonLdNodeRenderer::INCLUDE_PARAMETERS, [], nil, nil, linked_stored_filter_key)}"]
    end
  end

  # Each worker loads its own record, so what a render hydrates is collectible the instant it returns
  # and peak RAM follows the worker count rather than the batch size. The extra PK lookup per miss is
  # dwarfed by the render.
  #
  # @param misses [Hash{String => String}] cache key per id, for the ids that have to be rendered
  def render_misses(bucket, misses)
    fresh = Concurrent::Map.new
    queue = DataCycleCore::WorkerPool.new(num_workers)
    misses.each do |id, key|
      queue.append do
        node = node_renderer.node(bucket, id)
        fresh[key] = node unless node.nil?
      end
    end
    queue.wait!

    fresh
  end

  # Rendering churns tens of thousands of transient objects per node, and left to age into the old
  # generation they push RSS up without the live slot count moving (measured: 700MB -> 1GB+ and
  # rising). Collecting per batch gives jemalloc's decay purge something to unmap, at tens of ms
  # against seconds of rendering - so only a batch that rendered something pays it.
  def reclaim_memory
    GC.start
  end

  def node_renderer
    @node_renderer ||= JsonLdNodeRenderer.new(
      locales: @locales, logger: @logger, endpoint_id: @endpoint.id,
      stored_filter: @stored_filter, watch_list: @watch_list, linked_stored_filter: @linked_stored_filter
    )
  end

  # Capped below the default (which derives from the connection pool size) so a large pool cannot
  # overload the server now that endpoints run in-process rather than in forked children.
  def num_workers
    @num_workers ||= [DataCycleCore::WorkerPool.default_num_workers - 1, 5].min
  end

  # Only sizes the Redis round-trip and the in-flight rendered-string buffer, both of which are cheap;
  # peak RAM is set by the worker count instead, see #render_misses.
  def batch_size
    @batch_size ||= ENV.fetch('DC_EXPORT_JSONLD_BATCH_SIZE', 100).to_i.clamp(1, 1000)
  end

  # A method, not a constant: the jitter is then drawn per batch, rather than pinning every node one
  # process writes to the same expiry, which would drop them out of the cache together.
  def cache_options = { expires_in: 1.year + Random.rand(7.days) }

  def with_retries
    attempt = 1

    begin
      yield
    rescue StandardError => e
      unless attempt < MAX_ATTEMPTS
        @logger.error("[FAILED][#{@endpoint.id}] Error: #{e.message}\n#{e.backtrace.first(10).join("\n")}")

        raise
      end

      @logger.info("[RETRYING][#{@endpoint.id}] attempt: #{attempt}")
      attempt += 1
      retry
    end
  end

  def export_directory(folder_path)
    segments = folder_path.to_s.split('|').map(&:strip)
    directory = Rails.public_path.join('uploads', 'export')
    directory = directory.join(*segments) if segments.present?
    FileUtils.mkdir_p(directory)

    directory
  end

  def tmp_path = @directory.join("#{@endpoint.id}.jsonld.tmp")
  def final_path = @directory.join("#{@endpoint.id}.jsonld")
  def fingerprint_path = @directory.join("#{@endpoint.id}.jsonld.fingerprint")
end
