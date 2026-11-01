# frozen_string_literal: true

# [#52411] WriteExifDataJob used to rewrite images in place but keep the checksum of the upload, so
# every variant processed afterwards raised ActiveStorage::IntegrityError, and thumb_preview, web,
# default and dynamic returned nil. The job runs only for Bild and ImageObject contents whose template
# has exif keys. Where such a template exists, every image is checked, because nothing recorded which
# files the job rewrote.
#
# The rebuild waits an hour: a jobs container the deploy has not replaced yet runs the task without its
# content type argument, so it would read every blob into memory, videos included.
class RepairExifWrittenImageChecksums < ActiveRecord::Migration[8.1]
  def up
    exif_written = DataCycleCore::ThingTemplate.where(template_name: ['Bild', 'ImageObject']).any? { |template| template.template_thing.exif_property_names.present? }
    return say('neither Bild nor ImageObject has exif keys, no checksum to repair') unless exif_written

    DataCycleCore::RunTaskJob.set(wait: 1.hour).perform_later('dc:assets:rebuild_blob_checksums', ['image/'])
  end

  def down
  end
end
