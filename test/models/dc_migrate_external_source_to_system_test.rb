# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class DcMigrateExternalSourceToSystemTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @external_system = DataCycleCore::ExternalSystem.first
    end

    # The task demotes every content of the collection before it downloads, so the download has to
    # work for a content that has no primary system any more.
    test 'external_source_to_system demotes the contents of a collection and stores their files' do
      with_local_import_file do |path|
        image = create_content('Bild', { name: 'Migriertes Bild', content_url: path })
        image.update_columns(external_source_id: @external_system.id, external_key: 'MIG-1')
        watch_list = DataCycleCore::TestPreparations.create_watch_list(name: "Migration #{SecureRandom.hex(4)}")
        watch_list.things << image

        capture_io { DataCycleCore::RakeTaskService.invoke('dc:migrate:external_source_to_system', [watch_list.id]) }
        image.reload

        assert_nil image.external_source_id
        assert(image.external_system_syncs.exists?(external_system_id: @external_system.id, sync_type: 'duplicate', external_key: 'MIG-1'))
        assert_predicate image.asset, :present?
        assert image.content_url.end_with?("/assets/#{image.id}/#{image.asset.filename}")
      end
    end
  end
end
