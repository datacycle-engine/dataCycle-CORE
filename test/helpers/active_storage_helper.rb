# frozen_string_literal: true

module DataCycleCore
  module ActiveStorageHelper
    def upload_image(file_name)
      upload_asset(file_name)
    end

    def upload_video(file_name)
      upload_asset(file_name, 'videos')
    end

    def upload_audio(file_name)
      upload_asset(file_name, 'audio')
    end

    def upload_pdf(file_name)
      upload_asset(file_name, 'pdf')
    end

    def upload_text_file(file_name)
      upload_asset(file_name, 'text_file')
    end

    def upload_svg_image(file_name)
      svg_upload = { image: { format: DataCycleCore::Image.extension_white_list + ['svg'] } }.with_indifferent_access
      DataCycleCore.stub(:uploader_validations, svg_upload) { upload_image(file_name) }
    end

    def upload_asset(file_name, type = 'images')
      file_path = File.join(DataCycleCore::TestPreparations::ASSETS_PATH, type, file_name)
      asset = "DataCycleCore::#{type.singularize.camelize}".constantize.new
      asset.file.attach(io: File.open(file_path), filename: file_name)
      asset.creator_id = @current_user.try(:id)
      asset.save
      perform_enqueued_jobs

      assert_predicate(asset, :persisted?)
      assert_predicate(asset, :valid?)
      assert_predicate(asset.file, :attached?)

      asset.reload
    end

    # Asset#remote_file_url accepts a local path only below Rails.root/private/import, so a test that
    # downloads a file without a network stages a fixture there.
    # @yieldparam path [String] the staged copy, removed again afterwards
    def with_local_import_file(source_file = File.join(DataCycleCore::TestPreparations::ASSETS_PATH, 'images', 'test_rgb.jpeg'), extension: '.jpeg', import_dir: Rails.root.join('private', 'import'))
      FileUtils.mkdir_p(import_dir)
      tmp_file = Tempfile.new(['local_import', extension], import_dir)
      FileUtils.cp(source_file, tmp_file.path)

      yield tmp_file.path
    ensure
      tmp_file&.close!
    end

    def active_storage_url_for(file)
      return if file.blank?

      DataCycleCore::ActiveStorageService.with_current_options do
        file.url
      end
    end
  end
end
