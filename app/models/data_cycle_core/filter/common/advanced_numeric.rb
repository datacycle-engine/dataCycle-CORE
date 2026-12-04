# frozen_string_literal: true

module DataCycleCore
  module Filter
    module Common
      # Filters on the numeric advanced attributes, which Content::UpdateSearch keeps in
      # searches.advanced_attributes as an array of numbers per attribute ({"width": [1920]}).
      module AdvancedNumeric
        # The attributes searches carries an expression index and statistics for, over the
        # expression #indexed_value builds (migrations AddInternalContentScoreIndexToSearches and
        # AddScoreIndexesToSearches). The filter compares that expression, so Postgres knows how many
        # rows match and can start from the index. It can do neither for the EXISTS over every value
        # of the array, and guesses its row count instead, which decides whether the query starts there.
        #
        # The comparison reads the first value only, so an attribute belongs here only if it holds
        # one value per content and locale. internal_content_score does by construction
        # (Feature::ContentScore computes one per content); content_score and feratel_content_score
        # are single `number` properties of entity templates only, so
        # Content::UpdateSearch#walk_advanced, which adds the values of embedded objects, never adds
        # a second one. On Rheinland-Pfalz, 4.4 million rows hold exactly one internal_content_score,
        # 818,299 one content_score and 792,840 one feratel_content_score.
        INDEXED_ATTRIBUTES = ['internal_content_score', 'content_score', 'feratel_content_score'].freeze

        # Narrows to contents with a value of +attribute_path+ in the requested bounds.
        #
        # @param value [Hash] `min` and/or `max`, or `equals`, as strings or numbers
        # @param attribute_path [String] the key in searches.advanced_attributes, e.g. 'width'
        # @return [DataCycleCore::Filter::Search]
        def equals_advanced_numeric(value = nil, attribute_path = nil)
          advanced_numeric(value, attribute_path, :equal)
        end

        alias equals_advanced_number equals_advanced_numeric

        # Narrows to contents with +attribute_path+ but no value of it in the requested bounds.
        #
        # @param value [Hash] `min` and/or `max`, or `equals`, as strings or numbers
        # @param attribute_path [String] the key in searches.advanced_attributes, e.g. 'width'
        # @return [DataCycleCore::Filter::Search]
        def not_equals_advanced_numeric(value = nil, attribute_path = nil)
          advanced_numeric(value, attribute_path, :not_equal)
        end

        alias not_equals_advanced_number not_equals_advanced_numeric

        private

        def advanced_numeric(value = nil, attribute_path = nil, comparison = nil)
          return self unless value.is_a?(Hash) && value.stringify_keys!.any? { |_, v| v.present? } && attribute_path.present? && comparison.present?

          if value.key?('equals') || value.key?('not_equals')
            lower = upper = (value['equals'] || value['not_equals'])&.to_f
          else
            lower = value&.dig('min').presence&.to_f
            upper = value&.dig('max').presence&.to_f
          end

          return indexed_numeric(attribute_path, lower, upper, comparison) if INDEXED_ATTRIBUTES.include?(attribute_path)

          num_range = "[#{lower},#{upper}]"

          case comparison
          when :equal
            query_string = sanitize_sql(['EXISTS(SELECT 1 FROM jsonb_array_elements(searches.advanced_attributes -> ?) pil WHERE ?::numrange @> (pil)::decimal)', attribute_path, num_range])
          when :not_equal
            query_string = sanitize_sql(['NOT(EXISTS(SELECT 1 FROM jsonb_array_elements(searches.advanced_attributes -> ?) pil WHERE ?::numrange @> (pil)::decimal))', attribute_path, num_range])
          else
            return self
          end

          advanced_query(query_string, attribute_path)
        end

        # A missing bound leaves that side open, as in the numrange of the EXISTS form. A missing
        # attribute makes #indexed_value NULL, which no comparison matches, so :not_equal needs no
        # separate test that the attribute exists. The EXISTS form answers :not_equal otherwise on
        # one shape only, an empty array, which it counts as present without a value in bounds:
        # Content::UpdateSearch#parse_advanced_data stores no attribute without a value.
        def indexed_numeric(attribute_path, lower, upper, comparison)
          first_value = indexed_value(attribute_path)

          case comparison
          when :equal
            within = [(sanitize_sql(["#{first_value} >= ?", lower]) if lower), (sanitize_sql(["#{first_value} <= ?", upper]) if upper)].compact
            condition = within.empty? ? "#{first_value} IS NOT NULL" : within.join(' AND ')
          when :not_equal
            outside = [(sanitize_sql(["#{first_value} < ?", lower]) if lower), (sanitize_sql(["#{first_value} > ?", upper]) if upper)].compact
            condition = outside.empty? ? 'FALSE' : outside.join(' OR ')
          else
            return self
          end

          advanced_query("(#{condition})", attribute_path, true, true)
        end

        # The first value of +attribute_path+ as numeric, or NULL where there is none or it is no
        # number, so a stray string cannot fail the write into searches that maintains the index.
        # Postgres uses the index and the statistics only for this exact expression, which the
        # migration repeats; test/models/filter/common/advanced_numeric_test.rb checks that the
        # filter still reaches both.
        def indexed_value(attribute_path)
          sanitize_sql(["(CASE WHEN jsonb_typeof(searches.advanced_attributes -> :path -> 0) = 'number' THEN (searches.advanced_attributes -> :path -> 0)::numeric END)", { path: attribute_path }])
        end
      end
    end
  end
end
