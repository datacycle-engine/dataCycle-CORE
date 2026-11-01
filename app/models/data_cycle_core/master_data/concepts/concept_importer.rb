# frozen_string_literal: true

module DataCycleCore
  module MasterData
    module Concepts
      class ConceptImporter
        include Extensions::Mappings

        # only Inhaltstypen gets be deduplicated and merged, all others are overwritten
        DEDUPLICATE = ['Inhaltstypen'].freeze
        MERGE = ['Inhaltstypen'].freeze

        attr_reader :errors, :warnings, :counts, :concept_mappings

        def initialize(paths: nil, import_concepts: true, import_mappings: true)
          @paths = Array.wrap(paths).presence || [DataCycleCore.default_template_paths, DataCycleCore.template_path].flatten.uniq.compact
          @errors = []
          @warnings = []
          @concept_schemes = {}
          @concept_mappings = {}
          @mapping_files_by_full_path = {}
          @counts = {
            concept_schemes: 0,
            concepts: 0,
            concept_mappings: 0
          }

          load_concepts if import_concepts
          load_concept_mappings if import_mappings
        end

        def import
          return unless valid?

          ActiveRecord::Base.transaction(joinable: false, requires_new: true) do
            ActiveRecord::Base.connection.exec_query('SET LOCAL statement_timeout = 0;')

            insert_concept_schemes
            raise ActiveRecord::Rollback if @errors.present?

            add_missing_concept_scheme_descriptions
            raise ActiveRecord::Rollback if @errors.present?

            insert_concepts
            raise ActiveRecord::Rollback if @errors.present?
          end

          ActiveRecord::Base.transaction(joinable: false, requires_new: true) do
            ActiveRecord::Base.connection.exec_query('SET LOCAL statement_timeout = 0;')

            insert_concept_mappings
            raise ActiveRecord::Rollback if @errors.present?
          end
        end

        def valid?
          @errors.blank?
        end

        # rubocop:disable-next Rails/Output
        def render_errors
          return if @errors.blank?

          puts AmazingPrint::Colors.red('🔥 the following errors were encountered during import:')
          ap @errors
        end

        # rubocop:disable-next Rails/Output
        def render_warnings
          return if @warnings.blank?

          puts AmazingPrint::Colors.yellow('🧐 the following warnings were encountered during import:')
          ap @warnings
        end

        private

        def insert_concept_schemes
          return if @concept_schemes.blank?

          external_keys = @concept_schemes.values.pluck(:external_key)
          # A scheme an operator deleted must not come back on the next config import, and a deleted
          # one now lives in concept_scheme_histories (see ConceptScheme::History).
          existing = DataCycleCore::ConceptScheme.where(external_key: external_keys).pluck(:external_key) +
                     DataCycleCore::ConceptScheme::History.where(external_key: external_keys).pluck(:external_key)
          to_insert = @concept_schemes.reject { |_, v| v[:external_key]&.in?(existing) }

          return if to_insert.blank?

          DataCycleCore::ConceptScheme.insert_all(
            to_insert.values.map { |cs| cs.slice(:name, :internal, :visibility, :external_key, :external_system_id, :description_i18n) }
          )

          @counts[:concept_schemes] = to_insert.size
        rescue StandardError => e
          @errors.push("error inserting concept_schemes => #{e}")
        end

        # Fills the locales an existing tree's description lacks, as insert_concepts does with a concept's
        # translations, so a description maintained in the admin is never overwritten.
        def add_missing_concept_scheme_descriptions
          DataCycleCore::ConceptScheme.add_missing_descriptions(@concept_schemes.values)
        rescue StandardError => e
          @errors.push("error adding concept_scheme descriptions => #{e}")
        end

        def insert_concepts
          return if @concept_schemes.blank?

          loaded_cs = DataCycleCore::ConceptScheme.where(name: @concept_schemes.keys).index_by(&:name)

          @concept_schemes.each_value do |cs|
            concept_scheme = loaded_cs[cs[:name]]

            next if concept_scheme.blank? || concept_scheme.external_system_id != cs[:external_system_id]
            next if cs[:concepts].blank?

            concepts = Array.wrap(cs[:concepts])
            external_keys = concepts.pluck(:external_key)
            deleted_keys = DataCycleCore::Concept::History.where(external_system_id: cs[:external_system_id], external_key: external_keys).pluck(:external_key)
            concepts.reject! { |c| deleted_keys.include?(c[:external_key]) } # do not re-insert deleted concepts
            next if concepts.blank?

            # Counted from the rows that appeared rather than from the keys that were missing
            # beforehand: the two agree only while the import is idempotent, so the prediction
            # stays silent on the one run worth reporting - under #41458's too-narrow ON CONFLICT
            # target it said 87 while 688 rows were written.
            scheme_concepts = DataCycleCore::Concept.where(concept_scheme_id: concept_scheme.id)
            before = scheme_concepts.count

            concept_scheme.insert_all_external_concepts(concepts)
            @counts[:concepts] += scheme_concepts.count - before
          rescue StandardError => e
            @errors.push("error inserting concepts for #{cs[:name]} => #{e}")
          end
        end

        def load_concepts
          @paths.each do |path|
            load_concepts_from_path(path)
          end

          post_transformation!

          @concept_schemes
        end

        def load_concepts_from_path(file_path)
          Dir[File.join(file_path, 'classifications.yml')].each do |path|
            data = Array.wrap(YAML.safe_load(File.open(path.to_s), permitted_classes: [Symbol], aliases: true))

            append_concept_schemes!(data)
          rescue StandardError => e
            @errors.push("error loading YML File (#{path}) => #{e.message}")
          end
        end

        def append_concept_schemes!(data)
          data.each do |concept_scheme_data|
            concept_scheme = parse_concept_scheme(concept_scheme_data)
            key = concept_scheme[:name]

            if MERGE.include?(key) && @concept_schemes.key?(key)
              existing_concepts = @concept_schemes[key][:concepts]
              @concept_schemes[key].merge!(concept_scheme)
              @concept_schemes[key][:concepts] = existing_concepts + concept_scheme[:concepts]
            else
              @concept_schemes[key] = concept_scheme
            end

            deduplicate_concepts!(@concept_schemes[key][:concepts]) if DEDUPLICATE.include?(key)
          end
        end

        def deduplicate_concepts!(concepts)
          concepts.reverse!
          concepts.uniq! { |c| c[:name] }
          concepts.reverse!
        end

        def parse_concept_scheme(data)
          if data.key?('name')
            parse_concept_scheme_hash(data)
          else
            parse_concept_scheme_legacy(data)
          end
        end

        def parse_concept_scheme_hash(data)
          cs_data = data.slice('name', 'internal', 'mappable', 'visibility', 'external_source', 'external_key')
          cs_data['external_key'] = cs_data['name'] if cs_data['external_key'].blank?

          if data['description'].present?
            translations = data['description'].is_a?(::Hash) ? data['description'] : { I18n.locale => data['description'] }
            cs_data['description_i18n'] = translations.symbolize_keys.compact_blank
          end

          cs_data['concepts'] = parse_concepts(data['concepts'], cs_data['name'])
          cs_data.symbolize_keys
        end

        def parse_concept_scheme_legacy(data)
          name = data.keys.first
          internal = false

          if name.starts_with?('$$') # '$$' prefix for interal concept_schemes
            name = name[2..]
            internal = true
          end

          split_data = name.split('|').map(&:squish)
          name = split_data[0]
          visibility = split_data[1]&.split(',')&.map(&:squish) || []

          {
            name: name,
            internal: internal,
            visibility: visibility,
            external_key: name,
            concepts: parse_concepts(data.values.first, name)
          }
        end

        def parse_concepts(data, parent_key = nil)
          concepts = []
          return concepts if data.blank?

          data.map do |concept|
            if concept.is_a?(::Hash) && concept.key?('name')
              concepts.concat(parse_concept_hash(concept, parent_key))
            else
              concepts.concat(parse_concept_legacy(concept, parent_key))
            end
          end

          concepts
        end

        def concept_external_key(data, parent_key)
          internal_name = data['name']
          internal_name = data['name_i18n'].values_at(*I18n.available_locales).compact.first if data.key?('name_i18n')
          [parent_key, internal_name].compact.join(' > ')
        end

        def parse_concept_hash(data, parent_key = nil)
          c_data = data.slice('name', 'internal', 'assignable', 'uri', 'description', 'external_key')
          c_data['name_i18n'] = c_data.delete('name').symbolize_keys if c_data['name'].is_a?(::Hash)
          c_data['description_i18n'] = c_data.delete('description').symbolize_keys if c_data['description'].is_a?(::Hash)
          c_data['external_key'] = concept_external_key(c_data, parent_key) if c_data['external_key'].blank?
          c_data['parent_external_key'] = parent_key

          child_concepts = parse_concepts(data['concepts'], c_data['external_key'])

          [c_data.symbolize_keys] + child_concepts
        end

        def parse_concept_legacy(data, parent_key = nil)
          name = data.is_a?(::Hash) ? data.keys.first : data
          internal = false

          if name.starts_with?('$$') # '$$' prefix for interal concepts
            name = name[2..]
            internal = true
          end

          # extract uri
          split_data = name.split('**').map(&:squish)
          uri = split_data[1]

          # extract description
          split_data = split_data[0].split('|').map(&:squish)
          name = split_data[0]
          description = split_data[1]
          external_key = [parent_key, name].compact.join(' > ')

          concept = {
            name: name,
            description: description,
            internal: internal,
            uri: uri,
            external_key: external_key,
            parent_external_key: parent_key
          }
          child_concepts = data.is_a?(::Hash) ? parse_concepts(data.values.first, external_key) : []

          [concept] + child_concepts
        end

        def post_transformation!
          external_sources = DataCycleCore::ExternalSystem.by_names_or_identifiers(@concept_schemes.values.pluck(:external_source).compact)
          es_mapping = external_sources.to_h { |es| [es.name, es.id] }.merge(external_sources.to_h { |es| [es.identifier, es.id] })

          @concept_schemes.each_value do |cs|
            cs[:visibility] = DataCycleCore.default_classification_visibilities if cs[:visibility].blank?
            cs[:visibility] = Array.wrap(cs[:visibility]).map(&:to_s)
              .flat_map { |v| v.in?(['all', 'default']) ? DataCycleCore.default_classification_visibilities : v }
              .uniq
            cs[:internal] = false if cs[:internal].nil?
            cs[:description_i18n] ||= {}
            es_id = es_mapping[cs.delete(:external_source)] if cs[:external_source].present?
            cs[:external_system_id] = es_id
            cs[:concepts].uniq! { |c| c[:external_key] } # deduplicate concepts by external_key
            cs[:concepts].each.with_index do |c, index|
              c[:order_a] = index
              c[:external_system_id] = es_id if es_id.present?
            end
          end
        end
      end
    end
  end
end
