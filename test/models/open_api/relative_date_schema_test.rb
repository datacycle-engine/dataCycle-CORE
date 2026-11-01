# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module OpenApi
    # Drift guard for the relative date bound (#49708): the OpenAPI document and
    # BaseContract::RELATIVE_DATE are hand-maintained mirrors, and
    # FiltersContractParityTest compares top-level filter keys only.
    class RelativeDateSchemaTest < ActiveSupport::TestCase
      BOUNDS = ['min', 'max'].freeze

      def relative_date
        DataCycleCore::OpenApi::Schemas::Filters.schemas['RelativeDate']
      end

      def relative_date_ref
        { '$ref' => '#/components/schemas/RelativeDate' }
      end

      test 'RelativeDate mirrors the contract' do
        assert_equal(['n'], relative_date['required'])
        assert_equal(DataCycleCore::Filter::Common::Date::RELATIVE_DATE_UNITS, relative_date.dig('properties', 'unit', 'enum'))
        assert_equal(DataCycleCore::Filter::Common::Date::RELATIVE_DATE_MODES, relative_date.dig('properties', 'mode', 'enum'))
      end

      test 'the schedule bounds and the attribute bounds allow a RelativeDate' do
        schedule = DataCycleCore::OpenApi::Schemas::Filters.schemas['ScheduleFilter']
        attribute = DataCycleCore::OpenApi::Schemas::Filters.schemas['AttributeCondition']

        ['in', 'all.in'].each do |path|
          bounds = schedule.dig('properties', *path.split('.').flat_map { |key| [key, 'properties'] })

          BOUNDS.each do |bound|
            assert_includes(bounds.dig(bound, 'oneOf'), relative_date_ref, "schedule.#{path}.#{bound}")
          end
        end

        ['in', 'notIn'].each do |operator|
          BOUNDS.each do |bound|
            assert_includes(attribute.dig('properties', operator, 'properties', bound, 'oneOf'), relative_date_ref, "attribute.#{operator}.#{bound}")
          end

          assert_not_includes(attribute.dig('properties', operator, 'properties', 'equals', 'oneOf'), relative_date_ref)
        end
      end
    end
  end
end
