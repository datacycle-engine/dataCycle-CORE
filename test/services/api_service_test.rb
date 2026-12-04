# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ApiServiceTest < DataCycleCore::TestCases::ActiveSupportTestCase
    def service
      @service ||= Class.new { include DataCycleCore::ApiService }.new
    end

    test 'api_to_property_name strips api prefixes and normalizes' do
      assert_equal 'foo_bar', service.api_to_property_name('dc:fooBar')
      assert_equal 'baz', service.api_to_property_name('dcls:baz')
    end

    test 'api_advanced_attribute_mapping returns an array for unknown attributes' do
      assert_kind_of Array, service.api_advanced_attribute_mapping('dc:unknownAttribute')
    end

    test 'api_attribute_mapping returns an array for unknown attributes' do
      assert_kind_of Array, service.api_attribute_mapping('dc:unknownAttribute', 'string')
    end

    test 'api_advanced_attribute_type returns an array for unknown attributes' do
      assert_kind_of Array, service.api_advanced_attribute_type('dc:unknownAttribute')
    end

    test 'property_name_mapping returns nil for unknown property names' do
      assert_nil service.property_name_mapping('dc:unknownAttribute')
    end

    test 'preload_content_ids returns the id unchanged when it is a uuid' do
      uuid = '00000000-0000-0000-0000-000000000000'

      assert_equal uuid, service.preload_content_ids(uuid)
    end

    test 'preload_content_ids resolves a slug to a thing id' do
      # an unknown slug resolves to nil (no matching translation)
      assert_nil service.preload_content_ids('a-slug-that-does-not-exist')
    end

    test 'allowed_thread_count is computed from the connection pool size' do
      original = ENV.fetch('PUMA_MAX_THREADS', nil)
      ENV.delete('PUMA_MAX_THREADS')

      assert_kind_of Integer, DataCycleCore::ApiService.allowed_thread_count
    ensure
      ENV['PUMA_MAX_THREADS'] = original if original
    end

    # Either side of the first and the last day of November.
    STAMPS = ['2026-10-31 23:59:59', '2026-11-01 00:00:00', '2026-11-30 23:59:59', '2026-12-01 00:00:00'].freeze

    test 'apply_timestamp_query_string takes whole days from min to max' do
      assert_equal STAMPS[1..2], stamps_in(min: '2026-11-01', max: '2026-11-30')
      assert_equal STAMPS[1..], stamps_in(min: '2026-11-01T10:00')
      assert_equal STAMPS[..2], stamps_in(max: '2026-11-30')
      assert_equal STAMPS, stamps_in(min: '')
    end

    test 'apply_timestamp_query_string negated, as for notIn, leaves those days out' do
      assert_equal [STAMPS[0], STAMPS[3]], stamps_not_in(min: '2026-11-01', max: '2026-11-30')
      assert_equal STAMPS[..0], stamps_not_in(min: '2026-11-01T10:00')
      assert_equal STAMPS[3..], stamps_not_in(max: '2026-11-30')
      assert_empty stamps_not_in(min: '')
    end

    private

    def stamps_in(bounds)
      stamps_where(service.apply_timestamp_query_string(bounds, 'stamps.stamp'))
    end

    def stamps_not_in(bounds)
      stamps_where("NOT (#{service.apply_timestamp_query_string(bounds, 'stamps.stamp')})")
    end

    # NULL as well, which neither in nor notIn takes.
    def stamps_where(condition)
      connection = ActiveRecord::Base.connection
      rows = (STAMPS + [nil]).map { |stamp| "(#{connection.quote(stamp)}::timestamp)" }.join(', ')

      connection.select_values("SELECT stamp::text FROM (VALUES #{rows}) stamps(stamp) WHERE #{condition} ORDER BY stamp")
    end
  end
end
