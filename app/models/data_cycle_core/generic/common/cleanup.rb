# frozen_string_literal: true

module DataCycleCore
  module Generic
    module Common
      # Import strategy that destroys the contents of its system that nothing links to.
      module Cleanup
        # :nodoc:
        def self.import_data(utility_object:, options:)
          DataCycleCore::Generic::Common::ImportFunctions.logging_without_mongo(
            utility_object:,
            data_processor: method(:process_content).to_proc,
            options:
          )
        end

        # Destroys every unlinked content of the step's +dependent_types+ from this system.
        #
        # +external_key_prefix+ narrows that to the contents the import generated itself, e.g. the
        # mein.toubiz event locations keyed "Event Location - <md5>": without it a root template such
        # as POI loses every imported place that nothing links. Configure that mode as CleanupGenerated,
        # which refuses to run without the prefix. A generated content that carries an import sync
        # survived a duplicate merge with an imported place and holds that place's identity now, so
        # the step skips it although its key matches the prefix.
        #
        # @return [Integer] the number of contents handed to destroy
        def self.process_content(utility_object, options)
          items_count = 0
          external_source_id = utility_object.external_source.id
          dependent_types = options.dig(:import, :dependent_types)
          external_key_prefix = options.dig(:import, :external_key_prefix)

          dependent_types.each do |template_name|
            items = DataCycleCore::Thing
              .left_joins(:content_a)
              .where(template_name:, external_source_id:, content_contents: { id: nil })
            if external_key_prefix.present?
              items = items
                .where('things.external_key LIKE ?', "#{DataCycleCore::Thing.sanitize_sql_like(external_key_prefix)}%")
                .where.not(id: DataCycleCore::ExternalSystemSync.import.where(syncable_type: 'DataCycleCore::Thing').select(:syncable_id))
            end
            items_count += items.count
            items.find_each { |content| content.destroy_content(destroy_linked: true, destroy_locale: false) }
          end
          items_count
        end
      end
    end
  end
end
