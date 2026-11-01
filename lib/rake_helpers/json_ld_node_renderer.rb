# frozen_string_literal: true

# Renders the individual nodes of a flat APIv4 JSON-LD document (#50623).
#
# Every node - a thing from the result set, a linked thing, a concept, a scheme - renders through the
# same assigns here, so it looks the same whichever wave of JsonLdExportHelper's walk reached it first.
class JsonLdNodeRenderer
  # The include mode the export renders with. Flat mode itself hangs off the graph_references assign
  # (see DataCycleCore::FlatGraphHelper), not off this list.
  INCLUDE_PARAMETERS = [['full', 'recursive']].freeze

  # What a node looks like; bump it whenever a change alters that, as hoisting embedded contents out of
  # their host did. It namespaces the cached {json, refs} envelopes and feeds JsonLdExportFingerprint,
  # so a stale value serves nodes in the previous shape - or skips the run as unchanged altogether.
  NODE_SHAPE = 'full.recursive.flat.embedded'

  MAX_ATTEMPTS = 3

  def initialize(locales:, logger:, endpoint_id:, stored_filter: nil, watch_list: nil, linked_stored_filter: nil)
    @locales = locales
    @logger = logger
    @endpoint_id = endpoint_id
    @stored_filter = stored_filter
    @watch_list = watch_list
    @linked_stored_filter = linked_stored_filter
  end

  # @param bucket [Symbol] :things, :concepts or :schemes
  # @return [Class] the model a bucket's ids resolve through
  def model_for(bucket) = node_type(bucket).model

  # Renders one node and reports what it referenced. The rendered JSON stays a string all the way to
  # disk and into the cache: parsing it back and dumping it again rebuilt the whole object graph per
  # node and was the export's dominant allocation churn.
  #
  # @return [Hash, nil] {'json' => String, 'refs' => {'things' => [...], ...}}, or nil for an id whose
  #   row is gone - a wave's ids come from references cached for up to a year, so they outlive rows
  def node(bucket, id)
    content = model_for(bucket).find_by(id:)
    if content.nil?
      @logger.info("[SKIPPED][#{@endpoint_id}] #{bucket.to_s.singularize} #{id} no longer exists")
      return
    end

    references = nil
    json = with_retries(bucket, id) do
      # a fresh collector per attempt, so a retry does not leave the envelope carrying references the
      # written JSON never mentions - each would drag its own closure into the walk
      references = DataCycleCore::ApiRenderer::GraphReferences.new
      I18n.with_locale(content.first_available_locale(@locales)) do
        render(node_type(bucket).template, content:, references:)
      end
    end

    { 'json' => json, 'refs' => references.to_h.transform_keys(&:to_s) }
  end

  private

  def node_type(bucket) = DataCycleCore::ApiRenderer::GraphReferences::NODE_TYPES.fetch(bucket)

  def render(template, content:, references:)
    renderer.render_to_string(
      template:,
      layout: false,
      assigns: assigns(references),
      locals: { content:, options: node_options(content) }
    )
  end

  # The options every node renders with. The two concept partials carry no defaults of their own and
  # would drop skos:inScheme and skos:broader without an include list and an explicit field_filter.
  def node_options(content)
    {
      languages: @locales, include: INCLUDE_PARAMETERS, fields: [], field_filter: false, ancestor_ids: [],
      translatable_embedded: translatable_embedded?(content)
    }
  end

  # The flag describes the host attribute, not the content: in_language? lets an embedded content
  # through on it and _content_translations.jb publishes it as dc:multilingual. A hoisted node has no
  # host attribute left, so it resolves the flag from the link that put it into the @graph - hard-coded
  # it would mark every embedded node multilingual, or render a de-only one empty in an en export.
  #
  # @return [Boolean] the `translated` flag of the property the content is embedded in; false for
  #   anything not embedded
  def translatable_embedded?(content)
    return false unless content.try(:embedded?)

    embedding_property(content)&.dig('translated') || false
  end

  # content_content_links carries both directions of every link, so a link of the content's own also
  # matches here, as content_b of its reverse row: Templates::Extensions::LinkedInText gives every
  # template with a full-size text editor a linked_in_text/linked_to_text pair, embedded ones
  # included. Only the type: embedded property is the one that put the content into the @graph, so
  # the row is chosen by that rather than by whichever one the database hands back first.
  #
  # @return [Hash, nil] the host's definition of the property the content is embedded in
  def embedding_property(content)
    DataCycleCore::ContentContent::Link.with_relation.where(content_b_id: content.id).distinct.pluck(:content_a_id, :relation).each do |host_id, relation|
      definition = DataCycleCore::Thing.find_by(id: host_id)&.properties_for(relation)

      return definition if definition&.dig('type') == 'embedded'
    end

    nil
  end

  def assigns(references)
    {
      url_parameters: {}, include_parameters: INCLUDE_PARAMETERS, fields_parameters: [], field_filter: false,
      classification_trees_parameters: [], classification_trees_filter: false, expand_language: false,
      section_parameters: { links: 0 }, permitted_params: { section: { links: 0 } },
      language: @locales, api_subversion: nil, api_version: 4, api_context: 'api',
      watch_list: @watch_list, stored_filter: @stored_filter, linked_stored_filter: @linked_stored_filter,
      graph_references: references
    }
  end

  def with_retries(bucket, id)
    attempt = 1

    begin
      yield
    rescue SystemStackError, ActiveRecord::ConnectionTimeoutError => e
      unless attempt < MAX_ATTEMPTS
        @logger.error("[ERROR][#{@endpoint_id}] for #{bucket.to_s.singularize}: #{id}")
        @logger.error("[ERROR][#{@endpoint_id}] Error: #{e.message}\n#{e.backtrace.first(10).join("\n")}")

        raise
      end

      @logger.info("[RETRYING][#{@endpoint_id}] for #{bucket.to_s.singularize}: #{id} (attempt: #{attempt})")
      attempt += 1
      retry
    end
  end

  # Borrowed from ThingRendererV4, which decides the host and protocol a dc:entityUrl is built from -
  # a second source of those would drift from it.
  def renderer
    @renderer ||= DataCycleCore::ApiRenderer::ThingRendererV4.new.renderer
  end
end
