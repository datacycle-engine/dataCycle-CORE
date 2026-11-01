# frozen_string_literal: true

module DataCycleCore
  module MasterData
    module Templates
      module Extensions
        # Auto-geocoding records the coordinates it set in a property of its own (see
        # Feature::DataHash::AutoGeocode), which every template that opts into :auto_geocode: gets here
        # instead of from a mixin in each template definition. A template defining the key itself keeps
        # its own definition.
        #
        # Unlike ReusableEmbedded's flag, it is added whether the feature is enabled or not, so the
        # coordinates the feature set while enabled stay its own while it is disabled, and enabling it
        # needs no template import.
        module AutoGeocode
          # local: imports leave it alone. show only: the editor form does not submit it, an APIv4 push
          # may not write it (ui.edit.disabled), and the API lists its concept in dc:classification
          # anyway, as it does every concept of a content.
          OWNERSHIP_PROP = {
            label: 'Geocoding',
            type: 'classification',
            tree_label: DataCycleCore::Feature::AutoGeocode::GEOCODING_TREE,
            local: true,
            visible: ['show']
          }.freeze

          # @param templates [Array<Hash>] every transformed template, aggregates included, as
          #   TemplateImporter holds them
          # @return [void]
          def self.append_ownership_props!(templates)
            key = DataCycleCore::Feature::AutoGeocode::OWNERSHIP_PROPERTY

            templates.each do |template|
              next unless ownership_template?(template[:data])

              template[:data][:properties][key] ||= OWNERSHIP_PROP.deep_dup
            end
          end

          # true for a template that opts into :auto_geocode: - by its own :allowed:, else the global
          # one, as Feature::Base#configuration merges them - and is no embedded one, which is never
          # geocoded (Thing#geocodable?)
          #
          # @param data [Hash] a transformed template, or a ThingTemplate's schema
          # @return [Boolean]
          def self.ownership_template?(data)
            return false if data[:properties].nil? || data[:content_type] == 'embedded'

            config = data.dig(:features, :auto_geocode)
            return config[:allowed] == true if config.respond_to?(:key?) && config.key?(:allowed)

            DataCycleCore.features.dig(:auto_geocode, :allowed) == true
          end
        end
      end
    end
  end
end
