# frozen_string_literal: true

raise 'ActiveRecord::Relation#load_records is no longer available, check patch!' unless ActiveRecord::Relation.method_defined? :load_records
raise 'ActiveRecord::Relation#load_records arity != 1, check patch!' unless ActiveRecord::Relation.instance_method(:load_records).arity == 1

module DataCycleCore
  module Content
    module Extensions
      module SyncApi
        RESERVED_KEYS = [
          'external_source_id',
          'external_source',
          'last_sync_at',
          'last_successful_sync_at',
          'status',
          'external_system_syncs'
        ].freeze

        UNSERIALIZABLE_PROPERTY_TYPES = [
          *DataCycleCore::Content::Content::ASSET_PROPERTY_TYPES,
          *DataCycleCore::Content::Content::COLLECTION_PROPERTY_TYPES,
          *DataCycleCore::Content::Content::OEMBED_PROPERTY_TYPES,
          *DataCycleCore::Content::Content::TABLE_PROPERTY_TYPES
        ].freeze

        extend ActiveSupport::Concern

        def to_sync_data(locales: nil, preloaded: {}, ancestor_ids: [], included: [], classifications: [], attribute_name: nil, linked_stored_filter: nil)
          ancestor_proc = ->(a) { a[:id] == id }

          return if ancestor_ids.count(&ancestor_proc) >= 2

          languages = available_locales.presence || [I18n.locale]
          languages = locales if locales.present?
          new_ancestor_ids = ancestor_ids + [{ id:, attribute_name: }]
          preloaded = preload_sync_data(linked_stored_filter:) if preloaded.blank?

          data = languages.index_with do |lang|
            # the linked stored filter decides which relations are serialized, so its edits must expire the entry -
            # cache_version keeps updated_at's microseconds, two edits within one second still differ
            cache_key = "sync_api_v1_show/#{model_name.param_key}/#{id}/#{lang}/#{linked_stored_filter&.id}/#{linked_stored_filter&.cache_version}/#{cache_valid_since.to_i}"
            Rails.cache.fetch(cache_key, expires_in: 1.year + Random.rand(7.days)) do
              I18n.with_locale(lang) do
                to_sync_h(preloaded:, ancestor_ids: new_ancestor_ids, included:, classifications:, linked_stored_filter:)
              end
            end
          end

          data = data.with_indifferent_access

          unless embedded?
            if attribute_name.present?
              data[:attribute_name] = [attribute_name]
              included.unshift(data)
            end

            add_sync_included_data(data:, preloaded:, ancestor_ids: new_ancestor_ids, included:, classifications:, locales: languages, linked_stored_filter:)
          end

          if ancestor_ids.any?(&ancestor_proc)
            data['recursive'] = ancestor_ids.reject(&ancestor_proc).filter { |a| a[:attribute_name]&.in?(data[languages.first].keys) }.uniq
            return data
          end

          if new_ancestor_ids.size == 1
            data[:included] = included
            data[:classifications] = classifications
          end

          data
        end

        # A sync payload cannot carry an asset (the value is a binary in ActiveStorage) or a
        # collection (a set of contents), and table/oembed have no serializer here yet. Their keys
        # are dropped rather than emitted as null, because `to_sync_h` builds its hash with
        # `index_with`: a key it keeps travels to the other instance, where a null value would read
        # as an instruction to delete what is stored there. See the regression documented in
        # test/models/content/extensions/sync_api_serialize_test.rb.
        def unserializable_sync_property_names
          memoized_property_names(:unserializable_sync) { |definition| UNSERIALIZABLE_PROPERTY_TYPES.include?(definition['type']) }
        end

        def to_sync_h(**kwargs)
          keys = property_names -
                 non_payload_property_names -
                 unserializable_sync_property_names -
                 overlay_for_property_names - # exclude all overlay_for properties,
                 Array.wrap(overlay_name)     # as they are included in their original property
          keys
            .index_with { |key| attribute_to_sync_h(key, **kwargs) }
            .merge(sync_metadata)
            .tap { |sync_data|
              # sorted for the reason ContentLoader#load_classifications gives - each operand carries
              # Concept.default_scope's order, but appending one ordered list to another leaves no
              # order at all, and this is the value the consuming instance diffs
              sync_data['universal_classifications'] = (sync_data['universal_classifications'] + attribute_to_sync_h('mapped_concepts', **kwargs)).sort
            }
            .deep_stringify_keys
        end

        def attribute_to_sync_h(property_name, preloaded: {}, ancestor_ids: [], included: [], classifications: [], linked_stored_filter: nil)
          overlay_keys = (overlay_property_names + properties_with_overlay).uniq
          property_name_with_overlay = property_name
          property_name_with_overlay = "#{property_name}_#{overlay_name}" if overlay_keys.include?(property_name) && property_name != 'id'
          prop = properties_for(property_name) || {}

          if plain_property?(property_name, prop) || geo_property?(property_name, prop)
            send(property_name_with_overlay)&.as_json
          elsif classification_property?(property_name, prop)
            send(property_name_with_overlay).try(:pluck, :id)
          elsif linked_property?(property_name, prop)
            return [] if prop['link_direction'] == 'inverse'

            send(property_name_with_overlay, linked_stored_filter).try(:pluck, :id)
          elsif object_property?(property_name, prop)
            send(property_name_with_overlay).to_h.presence
          elsif embedded_property?(property_name, prop)
            return if property_name == overlay_name

            send(property_name_with_overlay)&.filter_map do |i|
              i.to_sync_data(locales: [I18n.locale], preloaded:, ancestor_ids:, included:, classifications:, attribute_name: property_name, linked_stored_filter:)
            end || []
          elsif schedule_property?(property_name, prop)
            send(property_name_with_overlay)&.filter_map { |s| s.to_h.except(:thing_id, :relation) } || []
          elsif property_name == 'mapped_concepts'
            mapped_ids = related_concept_contents.map(&:concept_id)

            preloaded['classifications']
              &.filter { |_k, v| v[:concept_id].in?(mapped_ids) }
              &.keys
          else
            raise StandardError, "Can not determine how to serialize #{property_name} for sync_api."
          end
        end

        def add_sync_included_data(data:, preloaded:, ancestor_ids:, included:, classifications:, locales:, linked_stored_filter: nil)
          data&.each_value do |translation|
            translation&.each do |key, value|
              next if RESERVED_KEYS.include?(key)

              if embedded_property_names.include?(key) && value.present?
                value.each do |v|
                  embedded_id = v&.values&.first&.dig('id')
                  next if embedded_id.nil?

                  new_ancestor_ids = ancestor_ids + [{ id: embedded_id, attribute_name: key }]

                  preloaded.dig('contents', embedded_id)&.add_sync_included_data(data: v, preloaded:, ancestor_ids: new_ancestor_ids, included:, classifications:, locales:, linked_stored_filter:)
                end

                next
              end

              if linked_property_names.include?(key) && value.present?
                value.each do |linked_id|
                  existing = included.detect { |item| locales.any? { |l| item.dig(l.to_s, 'id') == linked_id } }

                  if existing.present?
                    existing[:attribute_name].push(key) unless existing[:attribute_name].include?(key)
                  else
                    preloaded.dig('contents', linked_id)&.to_sync_data(preloaded:, ancestor_ids:, included:, classifications:, attribute_name: key, linked_stored_filter:)
                  end
                end
              end

              next unless classification_property_names.include?(key) && value.present?

              value.each do |classification_id|
                existing = classifications.detect { |c| c['id'] == classification_id }
                c_data = preloaded.dig('classifications', classification_id)

                next if c_data.blank?

                if existing.present?
                  existing['attribute_name'].push(key) unless existing['attribute_name'].include?(key)
                else
                  classifications.unshift(
                    c_data[:classification_hash]&.merge({
                      'ancestors' => c_data[:ancestors],
                      'attribute_name' => [key]
                    })
                  )
                end

                mapped_ids = c_data[:classification].mapped_inverse_concepts.map(&:id)

                next if mapped_ids.blank?

                preloaded['classifications']
                  .each_value do |v|
                    next unless mapped_ids.include?(v[:concept_id])

                    existing = classifications.detect { |c| c['id'] == v.dig(:classification_hash, 'id') }

                    if existing.present?
                      existing['attribute_name'].push('universal_classifications') unless existing['attribute_name'].include?('universal_classifications')
                    else
                      classifications.unshift(
                        v[:classification_hash]&.merge({
                          'ancestors' => v[:ancestors],
                          'attribute_name' => ['universal_classifications']
                        })
                      )
                    end
                  end
              end
            end
          end
        end

        def sync_metadata
          sm = {
            template_name:,
            updated_at:,
            created_at:,
            external_key:,
            external_source_id:,
            external_source: external_source&.identifier
          }

          unless embedded?
            sm = sm.merge({
              external_system_syncs: external_system_syncs.filter_map do |i|
                {
                  'external_key' => i.external_key || id,
                  'status' => i.status,
                  'last_sync_at' => i.last_sync_at,
                  'sync_type' => 'duplicate',
                  'last_successful_sync_at' => i.last_successful_sync_at,
                  'name' => i.external_system&.identifier
                }
              end
            })
          end

          sm
        end

        def to_sync_api_deleted
          {
            'id' => id,
            'deleted_at' => deleted_at
          }
        end

        def preload_sync_data(linked_stored_filter: nil)
          DataCycleCore::Thing.unscoped.where(id:).tap { |rel| rel.send(:load_records, [self]) }.preload_sync_data(linked_stored_filter:).last
        end

        class_methods do
          def preload_sync_data(linked_stored_filter: nil)
            content_ids = all.pluck(:id)

            return [], {} if content_ids.blank?

            preloaded_content_contents = all
              .recursive_content_content_a
              .select(:content_a_id, :relation_a, :content_b_id)

            if linked_stored_filter.present?
              preloaded_content_contents = preloaded_content_contents.joins(:content_b)
              preloaded_content_contents = preloaded_content_contents.where(content_b: { content_type: 'embedded' }).or(preloaded_content_contents.where(content_b: { id: linked_stored_filter.things_nested.select(:id).where('things.id = content_contents.content_b_id') }))
            end

            preloaded_content_contents = preloaded_content_contents.to_a

            preloaded = {}
            preloaded['contents'] = DataCycleCore::Thing
              .default_scoped
              .includes(:thing_template)
              .where(id: content_ids + preloaded_content_contents.pluck(:content_b_id))
              .preload(
                :translations,
                :external_source,
                :schedules,
                :geometries,
                :related_concept_contents,
                external_system_syncs: [:external_system],
                asset_contents: [:asset],
                concept_contents: [:concept],
                full_concept_contents: [{ concept: [:external_system, :concept_path, :mapped_inverse_concepts, { concept_scheme: [:external_system] }] }]
              )
              .index_by(&:id)

            preloaded['content_contents'] = preloaded_content_contents.group_by(&:content_a_id).transform_values! { |v| v.group_by(&:relation_a).transform_values! { |cc| cc.map(&:content_b_id) } }
            overlay_templates = DataCycleCore::ThingTemplate.where(template_name: preloaded['contents'].values.map(&:overlay_template_name).uniq).index_by(&:template_name)
            collected_concept_contents = preloaded['contents'].values.flat_map(&:full_concept_contents)
            concepts = collected_concept_contents.map(&:concept).index_by(&:id)
            full_concepts = concepts.merge(
              DataCycleCore::Concept
                .where(id: concepts.values.filter_map(&:concept_path).flat_map(&:ancestor_ids))
                .where.not(id: concepts.keys)
                .index_by(&:id)
            )
            # Sorted by concept id: index_by keeps the row order of full_concept_contents, which
            # carries no ORDER BY, and both readers turn this hash's order into payload order -
            # attribute_to_sync_h('mapped_concepts') returns its #keys, add_sync_included_data
            # unshifts one entry per #each_value into data['classifications'].
            preloaded['classifications'] = collected_concept_contents.map { |ccc|
              {
                classification: ccc.concept,
                concept_id: ccc.concept.id,
                classification_hash: concept_sync_hash(ccc.concept),
                ancestors: full_concepts
                  .values_at(*ccc.concept.concept_path.full_path_ids)
                  .map { |ca|
                    ca.as_json(only: [:id, :internal_name, :external_system_id, :external_key, :name_i18n, :description_i18n, :uri])
                      .merge({
                        'class_type' => 'DataCycleCore::Concept',
                        'external_system' => ca.external_system_identifier,
                        'primary_classification' => concept_sync_hash(ca).except('class_type', 'external_system')
                      })
                  } +
                  [
                    ccc.concept.concept_scheme.as_json(only: [:id, :name]).merge({
                      'class_type' => 'DataCycleCore::ConceptScheme',
                      'external_system' => ccc.concept.concept_scheme&.external_system&.identifier
                    })
                  ]
              }
            }.sort_by { |v| v[:classification].id }.index_by { |v| v[:classification].id }

            preloaded['concept_contents'] = preloaded['contents'].values.flat_map(&:concept_contents).group_by(&:content_data_id).transform_values! { |v| v.group_by(&:relation).transform_values! { |cc| cc.map(&:concept_id) } }
            preloaded['full_classifications'] = collected_concept_contents.group_by(&:thing_id).transform_values! do |v|
              v.map { |ccc| ccc.concept.id }
            end

            preloaded['contents'].each_value do |content|
              I18n.with_locale(content.first_available_locale) do
                content.instance_variable_set(:@overlay_property_names, content.overlay_template_name.present? ? Array.wrap(overlay_templates[content.overlay_template_name]&.property_names) : [])
                if content.overlay_allowed?
                  content.set_memoized_attribute(
                    content.overlay_name,
                    preloaded['contents'].values_at(*preloaded.dig('content_contents', content.id, content.overlay_name)) || []
                  )
                end

                content.linked_property_names.each do |k|
                  next if content.virtual_property?(k)

                  content.set_memoized_attribute(
                    k,
                    content.overlay_property_names.include?(k) ? preloaded['contents'].values_at(*preloaded.dig('content_contents', content.overlay_content&.id, k)).presence || preloaded['contents'].values_at(*preloaded.dig('content_contents', content.id, k)) : preloaded['contents'].values_at(*preloaded.dig('content_contents', content.id, k)),
                    linked_stored_filter,
                    content.overlay_property_names.include?(k)
                  )
                end

                content.embedded_property_names.each do |k|
                  next if content.virtual_property?(k)

                  if content.translatable_property?(k)
                    content.available_locales.each do |locale|
                      I18n.with_locale(locale) do
                        content.set_memoized_attribute(
                          k,
                          content.overlay_property_names.include?(k) ? preloaded['contents'].values_at(*preloaded.dig('content_contents', content.overlay_content&.id, k)).filter { |t| t&.translated_locales&.include?(locale) }.presence || preloaded['contents'].values_at(*preloaded.dig('content_contents', content.id, k)).filter { |t| t&.translated_locales&.include?(locale) } : preloaded['contents'].values_at(*preloaded.dig('content_contents', content.id, k)).filter { |t| t&.translated_locales&.include?(locale) },
                          nil,
                          content.overlay_property_names.include?(k)
                        )
                      end
                    end
                  else
                    content.set_memoized_attribute(
                      k,
                      content.overlay_property_names.include?(k) ? preloaded['contents'].values_at(*preloaded.dig('content_contents', content.overlay_content&.id, k)).presence || preloaded['contents'].values_at(*preloaded.dig('content_contents', content.id, k)) : preloaded['contents'].values_at(*preloaded.dig('content_contents', content.id, k)),
                      nil,
                      content.overlay_property_names.include?(k)
                    )
                  end
                end
              end
            end

            return preloaded['contents'].values_at(*content_ids).compact, preloaded
          end

          def to_sync_data(linked_stored_filter: nil)
            things, preloaded = all.preload_sync_data(linked_stored_filter:)

            things.map do |content|
              content.to_sync_data(
                locales: content.available_locales,
                preloaded:,
                linked_stored_filter:
              )
            end
          end

          # The `classification_hash` and the `primary_classification` inside each ancestor, both of
          # which used to be built from the Classification hanging off the alias. A concept is that
          # record now, so the two carry the same fields as before off one row - the keys stay put
          # because the sync consumer reads them, not the model.
          #
          # `name` and `description` go through +methods+: Mobility serves them out of name_i18n and
          # description_i18n, so they are not attributes and `only:` would drop them silently.
          def concept_sync_hash(concept)
            concept
              .as_json(only: [:id, :external_system_id, :external_key, :uri], methods: [:name, :description])
              .merge({
                'class_type' => 'DataCycleCore::Concept',
                'external_system' => concept.external_system_identifier
              })
          end
        end
      end
    end
  end
end
