# frozen_string_literal: true

require 'test_helper'
require DataCycleCore::Engine.root.join('db', 'data_migrate', '20261013134857_repair_exif_written_image_checksums')

module DataCycleCore
  class RepairExifWrittenImageChecksumsMigrationTest < DataCycleCore::TestCases::ActiveSupportTestCase
    test 'rebuilds the image checksums an hour later where Bild or ImageObject has exif keys' do
      thing = Object.new
      thing.define_singleton_method(:exif_property_names) { ['keywords'] }
      template = Object.new
      template.define_singleton_method(:template_thing) { thing }

      freeze_time do
        DataCycleCore::ThingTemplate.stub(:where, [template]) { RepairExifWrittenImageChecksums.new.up }

        assert_enqueued_with(job: DataCycleCore::RunTaskJob, args: ['dc:assets:rebuild_blob_checksums', ['image/']], at: 1.hour.from_now)
      end
    end

    test 'rebuilds nothing where neither has exif keys' do
      assert_no_enqueued_jobs(only: DataCycleCore::RunTaskJob) { RepairExifWrittenImageChecksums.new.up }
    end
  end
end
