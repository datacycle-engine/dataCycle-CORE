# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class DataLinkDownloadTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    before(:all) do
      @routes = Engine.routes
      @content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'Downloadable Article' })
      @creator = User.find_by(email: 'tester@datacycle.at')
      @serialize_config = DataCycleCore.features[:serialize].deep_dup
      @download_config = DataCycleCore.features[:download].deep_dup
    end

    setup do
      DataCycleCore.features[:serialize][:serializers][:json] = true
      DataCycleCore.features[:download][:downloader][:content][:thing][:serializers][:json] = true
    end

    def teardown
      DataCycleCore.features[:serialize][:serializers] = @serialize_config[:serializers].deep_dup
      DataCycleCore.features[:download][:downloader] = @download_config[:downloader].deep_dup
      DataCycleCore::Feature::Serialize.reload
      DataCycleCore::Feature::Download.reload
    end

    def download_link_for(receiver)
      DataCycleCore::DataLink.create!(item: @content, creator: @creator, receiver:, permissions: 'download')
    end

    test 'a download link signs a guest receiver in for the download' do
      data_link = download_link_for(User.find_by(email: 'guest@datacycle.at'))

      get download_data_link_path(data_link)

      assert_response :success
      assert_equal @content.name, response.parsed_body['headline']
    end

    test 'a download link sends everyone else to the login' do
      data_link = download_link_for(User.find_by(email: 'admin@datacycle.at'))

      get download_data_link_path(data_link)

      assert_redirected_to new_user_session_path
    end
  end
end
