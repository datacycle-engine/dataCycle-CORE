# frozen_string_literal: true

Rails.application.reloader.to_prepare do
  Rails.application.configure do
    config.active_storage.previewers = [
      DataCycleCore::Storage::Previewer::MuPdfPreviewer,
      DataCycleCore::Storage::Previewer::VideoPreviewer
    ]

    ActiveStorage::Blobs::ProxyController.include DataCycleCore::ErrorHandler

    # Active Storage draws POST /rails/active_storage/direct_uploads into every app, without a login
    # check. dataCycle stores uploads through DataCycleCore::AssetsController alone (#52503).
    ActiveStorage::DirectUploadsController.before_action { head :forbidden }
  end
end
