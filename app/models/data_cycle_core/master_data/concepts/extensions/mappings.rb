# frozen_string_literal: true

module DataCycleCore
  module MasterData
    module Concepts
      module Extensions
        # Loads classification_mappings.yml from every path and links each target concept to the
        # concepts mapped onto it.
        module Mappings
          private

          def insert_concept_mappings
            return if @concept_mappings.blank?

            new_links = []
            full_paths = (@concept_mappings.keys + @concept_mappings.values).flatten
            concept_ids = DataCycleCore::Concept
              .by_full_paths(full_paths)
              .each_with_object({}) { |concept, h| (h[concept.full_path] ||= []) << concept.id }

            # warnings, not @errors: an error rolls back every mapping of the run
            unresolved = full_paths.compact.uniq - concept_ids.keys
            @warnings.concat(unresolved.map { |full_path| "unresolved path in #{@mapping_files_by_full_path[full_path].to_a.join(', ')} => #{full_path}" })

            @concept_mappings.each do |key, value|
              next unless concept_ids.key?(key)

              Array.wrap(value).each do |v|
                next unless concept_ids.key?(v)

                concept_ids[key].each do |parent_id|
                  concept_ids[v].each do |child_id|
                    new_links.push({ parent_id:, child_id:, link_type: DataCycleCore::ConceptLink::LINK_TYPE_RELATED })
                  end
                end
              end
            end

            return if new_links.blank?

            result = DataCycleCore::ConceptLink.insert_all(new_links, unique_by: :index_concept_links_on_parent_id_and_child_id)

            @counts[:concept_mappings] = result.count
          end

          def load_concept_mappings
            @paths.each do |path|
              load_concept_mappings_from_path(path)
            end

            @concept_mappings = @concept_mappings.values.compact.reduce({}, :merge).compact
          end

          def load_concept_mappings_from_path(file_path)
            Dir[File.join(file_path, 'classification_mappings.yml')].each do |path|
              data = YAML.safe_load(File.open(path.to_s), permitted_classes: [Symbol], aliases: true)
              ungrouped = ungrouped_mapping_key(data)
              next @errors.push("error loading mappings YML File (#{path}) => '#{ungrouped}' is no group label: nest the mappings under one") if ungrouped

              append_concept_mappings!(data)
              record_mapping_file!(data, path)
            rescue StandardError => e
              @errors.push("error loading mappings YML File (#{path}) => #{e.message}")
            end
          end

          # A gem's mappings may list a path its own trees lack (`Inhaltstypen > Ort > Zimmer`), so an
          # unresolved path names its file to tell that apart from a typo in the project's own file.
          def record_mapping_file!(data, path)
            return unless data.is_a?(::Hash)

            data.each_value do |group|
              group&.each { |key, value| [key, *value].each { |full_path| (@mapping_files_by_full_path[full_path] ||= Set.new) << path } }
            end
          end

          # @return [String, nil] the first top-level key that holds a mapping (`Tags > A: Other > B`)
          #   instead of a group of them
          def ungrouped_mapping_key(data)
            return unless data.is_a?(::Hash)

            data.find { |_, group| !group.nil? && !group.is_a?(::Hash) }&.first
          end

          def append_concept_mappings!(data)
            return if data.blank?

            @concept_mappings.deep_merge!(data) do |_k, v1, v2|
              if (v1.is_a?(::Array) || v1.is_a?(String)) && (v2.is_a?(::Array) || v2.is_a?(String))
                Array.wrap(v1) + Array.wrap(v2)
              else
                v2
              end
            end
          end
        end
      end
    end
  end
end
