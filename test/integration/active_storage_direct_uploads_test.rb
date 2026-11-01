# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # The direct upload route Active Storage draws into every app (config/initializers/active_storage.rb).
  class ActiveStorageDirectUploadsTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    DIRECT_UPLOADS_PATH = '/rails/active_storage/direct_uploads'
    BLOB = { filename: 'notes.txt', byte_size: 5, checksum: Digest::MD5.base64digest('notes'), content_type: 'text/plain' }.freeze

    test 'a direct upload without a login is refused and stores no blob' do
      assert_no_difference -> { ActiveStorage::Blob.count } do
        post DIRECT_UPLOADS_PATH, params: { blob: BLOB }, as: :json
      end

      assert_response :forbidden
    end

    test 'a direct upload with a login is refused too, uploads go through the assets controller' do
      sign_in(DataCycleCore::User.find_by(email: 'admin@datacycle.at'))

      assert_no_difference -> { ActiveStorage::Blob.count } do
        post DIRECT_UPLOADS_PATH, params: { blob: BLOB }, as: :json
      end

      assert_response :forbidden
    end
  end
end
