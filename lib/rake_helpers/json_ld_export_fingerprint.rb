# frozen_string_literal: true

require 'rake_helpers/json_ld_node_renderer'

# Answers whether anything affecting an endpoint's exported document changed since the last run
# (#50623), so an unchanged endpoint costs one digest query instead of a full render.
#
# The digest covers the result set's (id, updated_at, cache_valid_since) and the render config, which
# between them catch every change that can alter the file - an edit to a linked content included, via
# the cache_valid_since fan-out onto the contents linking it.
class JsonLdExportFingerprint
  def initialize(endpoint:, locales:, watch_list: nil, linked_stored_filter: nil)
    @endpoint = endpoint
    @locales = locales
    @watch_list = watch_list
    @linked_stored_filter = linked_stored_filter
  end

  # @param thing_ids [Array<String>] the endpoint's result set
  # @return [String] the fingerprint to compare against the stored one and to persist after a write
  def for(thing_ids)
    "#{thing_ids.size}-#{data_digest(thing_ids)}-#{config_digest}"
  end

  private

  def data_digest(thing_ids)
    DataCycleCore::Thing.where(id: thing_ids).pick(
      Arel.sql("md5(coalesce(string_agg(id::text || ':' || coalesce(updated_at::text, '') || ':' || coalesce(cache_valid_since::text, ''), ',' ORDER BY id), ''))")
    )
  end

  def config_digest
    Digest::MD5.hexdigest(
      [@locales, JsonLdNodeRenderer::NODE_SHAPE, 4, @endpoint.updated_at, @watch_list&.updated_at, @linked_stored_filter&.linked_contents_cache_key].join('/')
    )
  end
end
