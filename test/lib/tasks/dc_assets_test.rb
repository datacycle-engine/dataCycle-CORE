# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class DcAssetsTest < DataCycleCore::TestCases::ActiveSupportTestCase
    test 'rebuild_blob_checksums repairs the stale checksums of the given content type only' do
      image = File.open(File.join(DataCycleCore::TestPreparations::ASSETS_PATH, 'images', 'test_rgb.jpeg')) { |io| ActiveStorage::Blob.create_and_upload!(io:, filename: 'test_rgb.jpeg') }
      text = ActiveStorage::Blob.create_and_upload!(io: StringIO.new('plain text'), filename: 'notes.txt')
      checksum = image.checksum
      [image, text].each { |blob| blob.update_columns(checksum: 'stale') }

      capture_io { DataCycleCore::RakeTaskService.invoke('dc:assets:rebuild_blob_checksums', ['image/']) }

      assert_equal checksum, image.reload.checksum
      assert_equal 'stale', text.reload.checksum
    end
  end
end
