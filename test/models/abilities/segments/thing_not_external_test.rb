# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # accessible_by reads the segment's SQL, can? its predicate: both answer the destroy rule.
  class ThingNotExternalSegmentTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      system = DataCycleCore::ExternalSystem.find_or_create_by!(name: 'Not-External-Origin') { |s| s.identifier = 'not-external-origin' }
      @internal = create_content('Artikel', { name: "Internal #{SecureRandom.hex(4)}" })
      @imported = create_content('Artikel', { name: "Imported #{SecureRandom.hex(4)}" })
      @imported.update!(external_source_id: system.id, external_key: 'NOT-EXTERNAL-KEY')
      @segment = DataCycleCore::Abilities::Segments::ThingNotExternal.new
    end

    test 'the SQL condition and the predicate keep the content without an origin only' do
      contents = DataCycleCore::Thing.where(id: [@internal.id, @imported.id])

      assert_equal [@internal.id], contents.where(@segment.scope).pluck(:id)
      assert_equal [@internal.id], contents.select { |content| @segment.include?(content) }.map(&:id)
    end
  end
end
