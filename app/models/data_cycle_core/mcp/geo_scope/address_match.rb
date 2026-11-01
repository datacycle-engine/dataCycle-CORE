# frozen_string_literal: true

module DataCycleCore
  module Mcp
    class GeoScope
      # The address stage of the cascade: a content's address, or that of its linked place, against
      # the place names of the resolved subtrees and the postal-code pattern configured for the place.
      class AddressMatch
        # The linked place whose address stands in for a content's own: schema.org location, the
        # venue of an event or where a picture was taken.
        LOCATION_RELATION = 'content_location'

        # @param concept_ids [Array<String>] the resolved subtrees, whose concept names are the localities
        # @param place_names [Array<String>] the names of the resolved concepts, keying the postal-code patterns
        def initialize(concept_ids:, place_names:)
          @concept_ids = concept_ids
          @place_names = place_names
        end

        # Whether the stage can decide anything for the place at all.
        def resolved?
          localities.present? || postal_code_pattern.present?
        end

        # The stage's condition on things; FALSE when the place has neither localities nor a pattern.
        # The LOCATION_RELATION place counts too, because an event rarely carries an address of its
        # own, its venue does.
        def to_sql
          own = address_condition('things')
          return 'FALSE' if own.nil?

          "(#{own} OR EXISTS (SELECT 1 FROM content_contents location_link " \
            'JOIN things location_place ON location_place.id = location_link.content_b_id ' \
            "WHERE location_link.content_a_id = things.id AND location_link.relation_a = #{quote(LOCATION_RELATION)} " \
            "AND #{address_condition('location_place')}))"
        end

        private

        def address_condition(table)
          conditions = []
          conditions << "#{address_field(table, 'address_locality')} IN (#{quote_list(localities)})" if localities.present?
          conditions << "#{address_field(table, 'postal_code')} ~ #{quote(postal_code_pattern)}" if postal_code_pattern.present?
          return if conditions.empty?

          "(#{conditions.join(' OR ')})"
        end

        # address lives in things.metadata, NOT in thing_translations.content -- a search in the
        # translations silently returns 0 hits although thing.to_h['address'] is populated.
        def address_field(table, key)
          "#{table}.metadata->'address'->>#{quote(key)}"
        end

        # Place names of the resolved subtrees, stripped of the administrative prefixes ("Gemeinde Egg"
        # -> "Egg"), because address_locality carries the bare place name.
        def localities
          # reorder(nil): the default_scope of Concept sorts by order_a/id, which raises an
          # InvalidColumnReference in PG together with DISTINCT on a single column.
          @localities ||= DataCycleCore::Concept
            .where(id: @concept_ids)
            .where.not(internal_name: nil)
            .reorder(nil)
            .distinct
            .pluck(:internal_name)
            .map { |name| strip_locality_prefix(name) }
            .uniq
        end

        # Without configured prefixes the name stays unchanged; the shipped list is the German one of
        # "Administrative Einheiten" (see Feature::Mcp.locality_prefix_pattern).
        def strip_locality_prefix(name)
          pattern = DataCycleCore::Feature::Mcp.locality_prefix_pattern

          pattern ? name.sub(pattern, '') : name
        end

        # Complements the name comparison, because in practice address_locality carries LOCALITIES
        # and name variants that do not exist as a concept in the administrative tree
        # (Riezlern/Hirschegg -> Gemeinde Mittelberg, "Lech am Arlberg" vs. "Lech"), and because the
        # tree itself can be incomplete (79 of 96 Vorarlberg municipalities). Without postal codes the
        # cascade loses 570 of its 5926 hits (LodgingBusiness, measured 2026-07-31) -- the largest
        # items are 6791 Sankt Gallenkirch and 6991/6992 Kleinwalsertal.
        #
        # Deliberately config and not code, so the assumption stays visible and maintainable:
        # postal-code spaces are instance-specific, so the gem ships the patterns empty. The filter
        # knows only the postal code, not the country -- four-digit neighbouring codes (NL/CH) lie in
        # the same number range and fall in with them. In vcloud-dev that is 6 contents against 570
        # correct ones; with a relevant foreign inventory this stage would need a country condition
        # rather than a narrower pattern.
        def postal_code_pattern
          @postal_code_pattern ||= DataCycleCore::Feature::Mcp.postal_code_patterns.values_at(*@place_names).compact.first
        end

        def quote(value)
          ActiveRecord::Base.connection.quote(value)
        end

        def quote_list(values)
          values.map { |v| quote(v) }.join(',')
        end
      end
    end
  end
end
