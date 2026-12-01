# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Generic
    module Common
      # Coverage for the Cleanup import strategy. It uses logging_without_mongo,
      # so a lightweight utility-object double (no Mongo) is enough.
      class CleanupCoverageTest < DataCycleCore::TestCases::ActiveSupportTestCase
        # minimal logger accepting the phase_* / close calls made by init_logging
        def logging_double
          Class.new {
            def phase_started(*) = nil
            def phase_finished(*) = nil
            def close = nil
          }.new
        end

        def utility_object
          source = struct_double(id: '00000000-0000-0000-0000-000000000001', name: 'Cleanup ES', identifier: 'cleanup-es')
          logger = logging_double
          Class.new {
            define_method(:external_source) { source }
            define_method(:init_logging) { |_type| logger }
            define_method(:step_label) { |_options| 'cleanup step' }
          }.new
        end

        test 'process_content counts (and would destroy) orphaned dependent contents' do
          count = DataCycleCore::Generic::Common::Cleanup.process_content(
            utility_object,
            { import: { dependent_types: ['POI'] } }
          )

          assert_equal(0, count)
        end

        test 'process_content with external_key_prefix destroys only the unlinked generated contents' do
          local_system = DataCycleCore::ExternalSystem.find_by(identifier: 'local-system')
          source = Struct.new(:external_source).new(local_system)
          generated = create_content('POI', { name: 'Cleanup Generated', external_key: 'Event Location - cleanup-unlinked', external_source_id: local_system.id })
          linked = create_content('POI', { name: 'Cleanup Linked', external_key: 'Event Location - cleanup-linked', external_source_id: local_system.id })
          imported = create_content('POI', { name: 'Cleanup Imported', external_key: 'cleanup-imported', external_source_id: local_system.id })
          merged = create_content('POI', { name: 'Cleanup Merged', external_key: 'Event Location - cleanup-merged', external_source_id: local_system.id })
          merged.external_system_syncs.create!(external_system: local_system, external_key: 'cleanup-merged-place', sync_type: DataCycleCore::ExternalSystemSync::SYNC_TYPES[:import])
          create_content('Event', { name: 'Cleanup Event', content_location: [linked.id] })

          count = DataCycleCore::Generic::Common::Cleanup.process_content(
            source,
            { import: { dependent_types: ['POI'], external_key_prefix: 'Event Location - ' } }
          )

          assert_equal(1, count)
          assert_nil(DataCycleCore::Thing.find_by(id: generated.id))
          assert(DataCycleCore::Thing.exists?(id: linked.id))
          assert(DataCycleCore::Thing.exists?(id: imported.id))
          assert(DataCycleCore::Thing.exists?(id: merged.id))
        end

        test 'CleanupGenerated refuses to run without external_key_prefix' do
          error = assert_raises(ArgumentError) do
            DataCycleCore::Generic::Common::CleanupGenerated.import_data(
              utility_object:,
              options: { import: { dependent_types: ['POI'] } }
            )
          end

          assert_match(/external_key_prefix/, error.message)
        end

        test 'CleanupGenerated with external_key_prefix runs the cleanup' do
          assert_nothing_raised do
            DataCycleCore::Generic::Common::CleanupGenerated.import_data(
              utility_object:,
              options: { import: { dependent_types: ['POI'], external_key_prefix: 'Event Location - ' } }
            )
          end
        end

        test 'import_data runs cleanup through logging_without_mongo' do
          assert_nothing_raised do
            DataCycleCore::Generic::Common::Cleanup.import_data(
              utility_object:,
              options: { import: { dependent_types: ['POI'] } }
            )
          end
        end
      end
    end
  end
end
