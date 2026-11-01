# frozen_string_literal: true

module DataCycleCore
  module Content
    # The contents that render a content into their own cached output: what a change to it
    # invalidates, and what DataCycleCore::Content::RelatedWebhooks re-exports.
    module CachedRelatedContents
      extend ActiveSupport::Concern

      # The links the walk climbs, as a condition on content_content_links d with the binds of
      # .climbed_link_binds: each one naming a relation, but a link read back from the content it
      # points to only where the linking content renders it (.inverse_link_renderers). The linking
      # content's template is looked up per link rather than joined: joined, the planner merges
      # against an index scan of all of things on every hop.
      CLIMBED_LINK_SQL = <<~SQL.squish
        d.relation IS NOT NULL
        AND CASE WHEN (:renderers::jsonb -> d.relation) IS NULL THEN TRUE
          ELSE (:renderers::jsonb -> d.relation) @> to_jsonb((SELECT linking.template_name FROM things linking WHERE linking.id = d.content_a_id))
        END
      SQL

      # {relation => [template_name, ...]} for every relation a link is read back under from the
      # content it points to (Tour#waypoint stores its links with inverse_of: tour, so a POI reads
      # them back as #tour), naming the templates that render that relation: one stored as a link of
      # their own, an inverse link the v4 api emits (DataCycleCore::OpenApi::PropertyFilter.renderable?),
      # or one a virtual property they emit reads - the overlay feature api-disables a base property
      # and emits it through its virtual <name>_overlay.
      #
      # Scanned once per process, like every schema scan DataCycleCore::ThingTemplate caches.
      # @return [Hash{String => Array<String>}]
      def self.inverse_link_renderers
        DataCycleCore::ThingTemplate.cached_schema_scan(:inverse_link_renderers) do
          properties_by_template = DataCycleCore::ThingTemplate.pluck(:template_name, Arel.sql("schema -> 'properties'")).to_h { |name, properties| [name, properties || {}] }

          inverse_relations = properties_by_template.values.flat_map { |properties|
            properties.filter_map do |name, definition|
              next unless DataCycleCore::Content::Content::LINKED_PROPERTY_TYPES.include?(definition['type'])

              definition['link_direction'] == 'inverse' ? name : definition['inverse_of']
            end
          }.uniq

          rendered_by_template = properties_by_template.transform_values { |properties| rendered_relations(properties) }

          inverse_relations.index_with do |relation|
            rendered_by_template.filter_map { |template_name, relations| template_name if relations.include?(relation) }
          end
        end
      end

      # @return [Hash{Symbol => String}] the binds CLIMBED_LINK_SQL reads
      def self.climbed_link_binds
        { renderers: inverse_link_renderers.to_json }
      end

      # @param properties [Hash] a template's property definitions
      # @return [Set<String>] what the template renders of what it may be linked under
      def self.rendered_relations(properties)
        properties.each_with_object(Set.new) do |(name, definition), relations|
          emitted = DataCycleCore::OpenApi::PropertyFilter.renderable?(definition)
          relations << name if emitted || definition['link_direction'] != 'inverse'
          next unless emitted

          Array.wrap(definition.dig('virtual', 'parameters')).each do |parameter|
            relations << DataCycleCore::MasterData::Templates::ComputeParameters.attribute_name(parameter.is_a?(::Hash) ? parameter['attribute'] : parameter)
          end
        end
      end
      private_class_method :rendered_relations

      # The walk over a relation of contents, the instance methods below start it from one.
      module ClassMethods
        # The contents themselves plus everything that renders them into its own cached output:
        # each parent that embeds or links them, then that parent's parents, walking upwards along
        # content_content_links for at most +DataCycleCore.cache_invalidation_depth+ hops. Downwards
        # is deliberately not covered — a child's output does not depend on its parents.
        #
        # This is the set to invalidate when these contents change, because an embedded content is
        # rendered inline into its parents' cached api fragments under the parents' cache keys.
        #
        # A link read back from the content it points to is climbed only where that content renders
        # it (.inverse_link_renderers). No api emits POI#tour, the read-back of Tour#waypoint, and
        # climbing it anyway made every waypoint's change reach every other waypoint of the tour.
        #
        # @return [ActiveRecord::Relation] the given contents and their ancestors
        def with_cached_related_contents
          tree_query = <<~SQL.squish
            WITH RECURSIVE paths (content_b_id, content_a_id, PATH) AS (
              SELECT things.id AS content_b_id,
                things.id AS content_a_id,
                ARRAY [things.id] AS path
              FROM things
              WHERE things.id IN (:id)
              UNION ALL
              SELECT DISTINCT ON (d.content_a_id) d.content_b_id, d.content_a_id, p.path || ARRAY[d.content_a_id]
              FROM paths p
              INNER JOIN content_content_links d ON p.content_a_id = d.content_b_id
              WHERE d.content_a_id != ALL (p.path)
              AND #{CLIMBED_LINK_SQL}
              AND ARRAY_LENGTH(p.path, 1) <= :depth
            )
            SELECT DISTINCT paths.content_a_id FROM paths
          SQL

          unscoped.where("#{table_name}.id IN (#{ActiveRecord::Base.send(
            :sanitize_sql_array, [tree_query, {
              id: all.pluck(:id),
              depth: DataCycleCore.cache_invalidation_depth,
              **CachedRelatedContents.climbed_link_binds
            }]
          )})")
        end
      end

      # Whether the walk climbs a link from this content, which is what lets it reach more than itself:
      # a tour linked only through its waypoints' POI#tour, which none of them renders, reaches nothing.
      # A history renders into no cached output.
      # @return [Boolean]
      def cached_related_contents?
        return false if history?

        DataCycleCore::ContentContent::Link
          .from('content_content_links d')
          .exists?(["d.content_b_id = :id AND #{CLIMBED_LINK_SQL}", { id:, **CachedRelatedContents.climbed_link_binds }])
      end

      # Whether any content links or embeds this one, rendered or not: the contents computing values or
      # duplicate candidates from this one are found among those (DataCycleCore::Thing::PropertyDependency,
      # DataCycleCore::ContentContent::Link.id_attribute_hash).
      # @return [Boolean]
      def linked_by_contents?
        return false if history?

        content_content_links_b.any?
      end

      # @see .with_cached_related_contents
      # @return [ActiveRecord::Relation] this content and its ancestors
      def with_cached_related_contents
        self.class.base_class.where(id: id).with_cached_related_contents
      end
    end
  end
end
