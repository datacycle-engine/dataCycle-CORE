# frozen_string_literal: true

module DataCycleCore
  module Generic
    module Common
      module ImportConceptSchemes
        module ClassMethods
          # These keys are written on insert; on a conflict Extensions::ImportConcepts#import_concept_schemes
          # writes only the keys in its update_only, so a key added here must join that list to reach existing schemes.
          ALLOWED_CONCEPT_SCHEME_KEYS = [:external_key, :name, :external_system_id, :visibility].freeze

          def import_data(utility_object:, options:)
            DataCycleCore::Generic::Common::ImportFunctions.import_concept_schemes(
              utility_object:,
              iterator: method(:load_concept_schemes).to_proc,
              data_processor: method(:process_content).to_proc,
              external_system_processor: method(:external_system_identifiers_to_ids).to_proc,
              options:
            )
          end

          def load_concept_schemes(filter_object:)
            filter_object.with_locale.without_deleted.query
          end

          def process_content(utility_object:, raw_data:, locale:, options:)
            return if raw_data.blank?
            return if options&.blank? || options[:import].blank?

            allowed_locales = (options.dig(:import, :locales) || utility_object.external_source.try(:default_options)&.symbolize_keys&.dig(:locales) || [locale]).map(&:to_s)

            return unless allowed_locales.include?(locale.to_s)

            I18n.with_locale(locale) do
              name = extract_property(raw_data, options, 'name')
              external_id = extract_property(raw_data, options, 'id').presence || name
              external_id_prefix = options.dig(:import, :external_id_prefix)

              return if external_id.blank? || name.blank?

              exclude = options.dig(:import, :exclude_concept_schemes)
              return if exclude.present? && exclude.include?(name)

              concept_scheme_name_mapping = options.dig(:import, :concept_scheme_name_mapping)&.stringify_keys
              name = concept_scheme_name_mapping&.dig(name) || name
              external_system_identifier = extract_property(raw_data, options, 'external_system_identifier')

              return if external_system_identifier.in?(Array.wrap(options[:current_instance_identifiers]))

              external_key = extract_property(raw_data, options, 'external_key') if external_system_identifier.present?
              external_key = [external_id_prefix, external_id].compact_blank.join if external_key.blank?

              {
                external_key:,
                external_system_id: utility_object.external_source&.id,
                name:,
                external_system_identifier:,
                visibility: default_visibility(options)
              }.compact
            end
          end

          def default_visibility(options)
            options.dig(:import, :concept_scheme_default_visibility) || DataCycleCore.default_classification_visibilities
          end

          def extract_property(data, options, identifier)
            path = options.dig(:import, :"concept_scheme_#{identifier}_path")
            path.present? ? data.dig(*path.split('.')) : data[identifier]
          end

          def external_system_identifiers_to_ids(data_array:, options:, utility_object:)
            external_system_identifiers = data_array.pluck(:external_system_identifier).compact.uniq

            if external_system_identifiers.present?
              external_systems = DataCycleCore::ExternalSystem.by_names_or_identifiers(external_system_identifiers).select(:id, :name, :identifier).as_json
              external_system_slugs = external_systems.pluck('name', 'identifier').flatten
              missing_systems = external_system_identifiers.filter { |esi| external_system_slugs.exclude?(esi) }

              if missing_systems.present? && options.dig(:import, :import_external_systems)
                now = Time.zone.now
                new_systems = DataCycleCore::ExternalSystem.insert_all(missing_systems.map { |ms| { name: ms, identifier: ms, created_at: now, updated_at: now } }, returning: [:id, :identifier, :name])
                external_systems += new_systems
              end

              data_array.filter { |row| row[:external_system_identifier].present? }.each do |row|
                es_id = external_systems.find { |es| es['identifier'] == row[:external_system_identifier] || es['name'] == row[:external_system_identifier] }&.dig('id')
                row[:external_system_id] = es_id if es_id.present?
              end
            end

            concept_schemes_by_name = DataCycleCore::ConceptScheme.all.group_by(&:name)

            data_array.filter_map do |row|
              existing = claim_concept_scheme(concept_schemes_by_name[row[:name]], row)

              # the name belongs to another source only: prefix it if import_duplicates is true, ignore it otherwise
              if existing.nil? && concept_schemes_by_name.key?(row[:name])
                next if options.dig(:import, :import_duplicates).blank?

                row[:name] = "#{utility_object.external_source.name} - #{row[:name]}"
                existing = claim_concept_scheme(concept_schemes_by_name[row[:name]], row)
                raise "ConceptScheme (#{row[:name]}) already exists from another source!" if existing.nil? && concept_schemes_by_name.key?(row[:name])
              end

              # a scheme of another name holds the import key: the upsert would rename it, so the row
              # is left out and the keyless scheme of the name stays as it is
              next if existing.present? && existing.name != row[:name]

              row[:external_key] = existing.external_key.presence || row[:external_key] if existing.present?

              row.slice(*ALLOWED_CONCEPT_SCHEME_KEYS)
            end
          end

          # The scheme of +row+'s system that the upsert hits. The upsert matches on
          # (external_system_id, external_key) and copied a keyless scheme on every run (Redmine #52971),
          # so a keyless winner takes +row+'s key first. When another scheme of the system already holds
          # that key, the upsert hits that one, and it is returned.
          #
          # @param concept_schemes [Array<DataCycleCore::ConceptScheme>, nil] the schemes named like +row+
          # @param row [Hash] a row of #process_content with its external_system_id resolved
          # @return [DataCycleCore::ConceptScheme, nil] nil when no scheme of +row+'s system has the name,
          #   or when the winner was destroyed since it was loaded and no scheme holds +row+'s key
          def claim_concept_scheme(concept_schemes, row)
            candidates = concept_schemes.to_a.select { |cs| cs.external_system_id == row[:external_system_id] }
            return if candidates.empty?

            holding_concepts = candidates.many? ? DataCycleCore::ConceptScheme.with_concepts.where(id: candidates.map(&:id)).ids : []
            concept_scheme = candidates.min_by do |cs|
              [
                cs.external_key.present? && cs.external_key == row[:external_key] ? 0 : 1,
                cs.external_key.present? ? 0 : 1,
                holding_concepts.include?(cs.id) ? 0 : 1,
                cs.created_at
              ]
            end

            return concept_scheme if concept_scheme.external_key.present? || row[:external_key].blank?

            find_key_holder = -> { DataCycleCore::ConceptScheme.find_by(external_system_id: concept_scheme.external_system_id, external_key: row[:external_key]) }
            key_holder = find_key_holder.call
            return key_holder if key_holder.present?
            # updates no row when the scheme was destroyed since it was loaded
            return concept_scheme if concept_scheme.update_columns(external_key: row[:external_key])

            find_key_holder.call
          end
        end

        extend ClassMethods
      end
    end
  end
end
