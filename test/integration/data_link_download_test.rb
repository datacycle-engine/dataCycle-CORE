# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'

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

    test 'a download link sends its signed-out receiver to the login, even a guest' do
      data_link = download_link_for(User.find_by(email: 'guest@datacycle.at'))

      get download_data_link_path(data_link)

      assert_redirected_to new_user_session_path
    end

    test 'a download link hands the download to its signed-in receiver' do
      receiver = User.find_by(email: 'guest@datacycle.at')
      data_link = download_link_for(receiver)

      sign_in(receiver)
      get download_data_link_path(data_link)

      assert_response :success
      assert_equal @content.name, response.parsed_body['headline']
    end

    test 'a download link that fails to serialize answers with the download error' do
      receiver = User.find_by(email: 'guest@datacycle.at')
      data_link = download_link_for(receiver)

      sign_in(receiver)
      DataCycleCore::Feature::Serialize.stub(:serializer_for_content, ->(*) { raise 'serializer exploded' }) do
        get download_data_link_path(data_link)
      end

      assert_redirected_to root_path
      assert_equal I18n.t('exceptions.data_cycle_core/error/download/serialization_error', locale: DataCycleCore.ui_locales.first), flash[:alert]
    end

    test 'a download link refuses every signed-in account but its receiver, even its creator' do
      data_link = download_link_for(User.find_by(email: 'guest@datacycle.at'))

      sign_in(@creator)
      get download_data_link_path(data_link)

      assert_redirected_to root_path
      assert_equal CanCan::AccessDenied.new.message, flash[:alert]
    end
  end
end
