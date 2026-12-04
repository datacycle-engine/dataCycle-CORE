# frozen_string_literal: true

module DataCycleCore
  module Generic
    module Common
      module DataReferenceTransformations
        extend Transformations::TransformationUtilities

        ExternalReference = Struct.new(:reference_type, :external_source_id, :external_key)

        ClassificationNameReference = Struct.new(:tree_name, :classification_name) do
          def classification_path
            [tree_name, classification_name]
          end
        end

        ClassificationUriReference = Struct.new(:tree_name, :uri) do
          def classification_identifier
            [tree_name, uri]
          end
        end

        # [#50050] Reference to an ArtificialIntelligenceAgent content: the degree of AI involvement
        # (external_key or uri of a concept of 'ODTA - AI-DegreeOfInvolvement') and, optionally, the
        # agent's name. Resolved - and created if needed - by AiAgentService.
        AiAgentReference = Struct.new(:degree, :name)

        def self.add_external_content_references(data, property_name, external_source_id, key_resolver)
          add_reference(data, property_name, key_resolver) do |key|
            ExternalReference.new(:content, external_source_id, key)
          end
        end

        def self.get_external_content_references(data, external_source_id, key_resolver)
          get_reference(data, key_resolver) do |key|
            ExternalReference.new(:content, external_source_id, key)
          end
        end

        def self.add_external_schedule_references(data, property_name, external_source_id, key_resolver)
          add_reference(data, property_name, key_resolver) do |key|
            ExternalReference.new(:schedule, external_source_id, key)
          end
        end

        def self.get_external_schedule_references(data, external_source_id, key_resolver)
          get_reference(data, key_resolver) do |key|
            ExternalReference.new(:schedule, external_source_id, key)
          end
        end

        def self.add_external_classification_references(data, property_name, external_source_id, key_resolver)
          add_reference(data, property_name, key_resolver) do |key|
            ExternalReference.new(:classification, external_source_id, key)
          end
        end

        def self.add_uc_references(data, external_source_id, key_resolver)
          add_external_classification_references(data, 'universal_classifications', external_source_id, key_resolver)
        end

        # only works for flat trees!!!
        def self.add_classification_name_references(data, property_name, tree_name, key_resolver, name_mapping_table = ->(v) { v })
          add_reference(data, property_name, key_resolver) do |key|
            ClassificationNameReference.new(tree_name, name_mapping_table.to_proc.call(key))
          end
        end

        # only works for flat trees!!!
        def self.get_classification_name_references(data, tree_name, key_resolver, name_mapping_table = ->(v) { v })
          get_reference(data, key_resolver) do |key|
            ClassificationNameReference.new(tree_name, name_mapping_table.to_proc.call(key))
          end
        end

        def self.add_classification_uri_references(data, property_name, tree_name, key_resolver, uri_mapping_table = ->(v) { v })
          add_reference(data, property_name, key_resolver) do |key|
            ClassificationUriReference.new(tree_name, uri_mapping_table.to_proc.call(key))
          end
        end

        # Links the AI agent of the delivered degree of AI involvement, so imported contents carry
        # their AI marking (e.g. Feratel's isAiGenerated, Contwise' aiGenerated, TTG's
        # AiOptimizedImage). References already present on the property are kept.
        #
        # @param degree_resolver [Proc, Array<String>] resolves the degree of involvement
        #   (odta:AIInvolved, odta:AIGenerated, odta:AIModified); blank values add no reference
        # @param name_resolver [Proc, Array<String>, nil] optionally resolves the agent's name, for
        #   suppliers that name their AI agent themselves. Paired with the degree at the same
        #   position, unless it resolves a single name for the whole record - that one names every
        #   degree, so a Proc does not have to repeat itself per degree.
        # @param property_name [String] the linked property to add the agent to; 'contributor' is
        #   where images and creative works carry it, override it only for a template that differs
        def self.add_ai_agent_references(data, degree_resolver, name_resolver = nil, property_name = 'contributor')
          names = name_resolver.present? ? get_reference(data, name_resolver, &:itself) : []
          # Paired by position, blank degrees dropped only afterwards: resolve_attribute_path plucks a
          # key missing from one item as nil, so both paths keep their positions.
          # A single resolved name names every degree - one agent at several degrees, not a pairing.
          # By size, not one?: one? counts truthy entries and would broadcast over a delivered blank.
          references = get_reference(data, degree_resolver, &:itself).each_with_index.filter_map do |degree, index|
            next if degree.blank?

            AiAgentReference.new(degree, (names.size == 1 ? names.first : names[index]).presence)
          end

          return data if references.blank?

          data.merge({ property_name => Array.wrap(data[property_name]) + references })
        end

        def self.get_reference(data, key_resolver, &)
          reference_keys = if key_resolver.respond_to?(:to_proc)
                             Array.wrap(key_resolver.to_proc.call(data)) || []
                           else
                             Array(resolve_attribute_path(data, key_resolver))
                           end

          reference_keys.map(&)
        end

        def self.add_reference(data, property_name, key_resolver, &)
          references = get_reference(data, key_resolver, &)

          if property_name == 'universal_classifications'
            data.merge({ property_name => (data[property_name] || []) + references })
          else
            data.merge({ property_name => references })
          end
        end

        def self.resolve_references(data)
          collected_references = collect_references(data)

          external_reference_mapping_table = create_external_reference_mapping_table(collected_references)
          classification_path_mapping_table = create_classification_path_mapping_table(collected_references)
          classification_uri_mapping_table = create_classification_uri_mapping_table(collected_references)
          classification_mapping_table = classification_path_mapping_table.merge(classification_uri_mapping_table)
          ai_agent_mapping_table = create_ai_agent_mapping_table(collected_references)

          replace_references(data, external_reference_mapping_table, classification_mapping_table, ai_agent_mapping_table)
        end

        def self.collect_references(data)
          case data
          when ExternalReference, ClassificationNameReference, ClassificationUriReference, AiAgentReference
            data
          when Hash
            data.values.map { |v| collect_references(v) }.flatten
          when Array
            data.map { |v| collect_references(v) }.flatten
          else
            []
          end
        end

        def self.create_external_reference_mapping_table(collected_references)
          collected_external_references = collected_references.grep(ExternalReference)

          collected_external_references.map(&:reference_type).uniq.map { |reference_type|
            {
              reference_type => collected_external_references.map(&:external_source_id).uniq.map { |external_source_id|
                external_keys = collected_external_references.select { |ref|
                  ref.external_source_id == external_source_id
                }.map(&:external_key)

                {
                  external_source_id => load_data(reference_type, external_source_id, external_keys.compact)
                }
              }.reduce(&:merge)
            }
          }.reduce(&:merge)
        end

        def self.create_classification_path_mapping_table(collected_references)
          load_classifications_by_path(
            collected_references.grep(ClassificationNameReference).map(&:classification_path)
          )
        end

        def self.create_classification_uri_mapping_table(collected_references)
          load_classifications_by_uri(
            collected_references.grep(ClassificationUriReference).map(&:classification_identifier)
          )
        end

        # The agents are created while the mapping table is built, as they are reference data
        # every importer links to (#50050).
        def self.create_ai_agent_mapping_table(collected_references)
          DataCycleCore::AiAgentService.mapping_table(collected_references.grep(AiAgentReference))
        end

        # No default for the agent table: the three-argument form would drop every AiAgentReference
        # silently, and a lost AI marking has to fail loudly instead.
        def self.replace_references(data, external_reference_mapping_table, classification_mapping_table, ai_agent_mapping_table)
          case data
          when ExternalReference
            external_reference_mapping_table.dig(data.reference_type, data.external_source_id, data.external_key&.to_s)
          when ClassificationNameReference
            classification_mapping_table[data.classification_path&.map(&:to_s)]
          when ClassificationUriReference
            classification_mapping_table[data.uri&.to_s]
          when AiAgentReference
            ai_agent_mapping_table[data]
          when Hash
            data.transform_values { |v| replace_references(v, external_reference_mapping_table, classification_mapping_table, ai_agent_mapping_table) }
          when Array
            data.filter_map { |v| replace_references(v, external_reference_mapping_table, classification_mapping_table, ai_agent_mapping_table) }.uniq
          else
            data
          end
        end

        def self.load_data(reference_type, external_source_id, external_keys)
          case reference_type
          when :content
            load_things(external_source_id, external_keys)
          when :classification
            load_classifications(external_source_id, external_keys)
          when :schedule
            load_schedules(external_source_id, external_keys)
          else
            raise "Unknown reference type: #{reference_type}"
          end
        end

        def self.load_things(external_source_id, external_keys)
          return {} if external_keys.blank?

          # #33550: external connections live in external_system_syncs now. to_h keeps the last value
          # per key, so order the primary origin last (it wins over duplicate syncs sharing the key) and
          # add updated_at/id as a stable tiebreak, so repeated imports resolve the same key to the same
          # Thing (is_primary alone is not unique across Things sharing a duplicate key).
          DataCycleCore::ExternalSystemSync
            .where(syncable_type: 'DataCycleCore::Thing', external_system_id: external_source_id, external_key: external_keys)
            .order(:is_primary, :updated_at, :id)
            .pluck(:external_key, :syncable_id)
            .to_h
        end

        def self.load_schedules(external_source_id, external_keys)
          return {} if external_keys.blank?

          DataCycleCore::Schedule
            .where(external_source_id:, external_key: external_keys)
            .pluck(:external_key, :id).to_h
        end

        def self.load_classifications(external_source_id, external_keys)
          return {} if external_keys.blank?

          DataCycleCore::Concept
            .where(external_system_id: external_source_id, external_key: external_keys)
            .assignable
            .reorder(nil)
            .pluck(:external_key, :id).to_h
        end

        def self.load_classifications_by_uri(classification_identifier)
          return {} if classification_identifier.blank?

          DataCycleCore::Concept
            .for_tree(classification_identifier.pluck(0).uniq)
            .where(uri: classification_identifier.pluck(1).uniq)
            .assignable
            .reorder(nil)
            .pluck(:uri, :id).to_h
        end

        def self.load_classifications_by_path(classification_paths)
          return {} if classification_paths.empty?

          preloadable_classification_trees = if instance_variable_defined?(:@preloadable_classification_trees)
                                               classification_paths.map(&:first) & Array.wrap(instance_variable_get(:@preloadable_classification_trees))
                                             else
                                               []
                                             end

          @peloaded_mappings ||= {}

          preloadable_paths = preloadable_classification_trees - @peloaded_mappings.keys.map(&:first)
          if preloadable_paths.any?
            @peloaded_mappings.merge!(
              DataCycleCore::Concept.includes(:concept_path)
                .for_tree(preloadable_paths)
                .assignable
                .reorder(nil)
                .to_h { |c| [c.full_path_names.reverse, c.id] }
            )
          end

          paths_to_load = classification_paths - @peloaded_mappings.keys

          return @peloaded_mappings if paths_to_load.empty?

          @peloaded_mappings.merge(
            DataCycleCore::Concept.by_full_path_arrays(paths_to_load)
              .assignable
              .reorder(nil)
              .to_h { |c| [c.full_path_names.reverse, c.id] }
          )
        end

        def self.clear_peloaded_mappings
          @peloaded_mappings = {}
        end
      end
    end
  end
end
