# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Feature
    module Downloads
      module Downloader
        module Archive
          module Zip
            class WatchListTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
              before(:all) do
                @routes = Engine.routes
                @current_user = User.find_by(email: 'tester@datacycle.at')
                image = upload_image('test_rgb.jpeg')
                image_data_hash = {
                  'name' => 'image_headline',
                  'asset' => image.id
                }
                @image = DataCycleCore::TestPreparations.create_content(template_name: 'Bild', data_hash: image_data_hash)
                @content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'Article Test' })
                @watch_list = DataCycleCore::TestPreparations.create_watch_list(name: 'TestWatchList')
                DataCycleCore::WatchListDataHash.find_or_create_by(watch_list_id: @watch_list.id, thing_id: @content.id)
                DataCycleCore::WatchListDataHash.find_or_create_by(watch_list_id: @watch_list.id, thing_id: @image.id)
                @serialize_config = DataCycleCore.features[:serialize].deep_dup
                @download_config = DataCycleCore.features[:download].deep_dup
              end

              setup do
                sign_in(@current_user)
              end

              test 'check if content collection serializer is disabled' do
                assert_not DataCycleCore.features.dig(:download, :downloader, :archive, :zip, :watch_list, :enabled)
                assert_not DataCycleCore::Feature::Download.allowed?(@watch_list, [:archive, :zip])

                get download_zip_watch_list_path(@watch_list), params: { serialize_format: { 'asset' => 1, 'json' => 1, 'xml' => 1 } }, headers: {
                  referer: watch_list_path(@watch_list)
                }

                assert_equal(302, response.status)
              end

              test 'enable content collection and test zip download' do
                DataCycleCore.features[:serialize][:serializers][:asset] = true
                DataCycleCore.features[:serialize][:serializers][:json] = true
                DataCycleCore.features[:serialize][:serializers][:xml] = true
                DataCycleCore.features[:download][:downloader][:archive][:zip][:enabled] = true
                DataCycleCore.features[:download][:downloader][:archive][:zip][:watch_list][:enabled] = true
                DataCycleCore.features[:download][:downloader][:archive][:zip][:watch_list][:serializers] = {
                  asset: true,
                  json: true,
                  xml: true
                }

                assert DataCycleCore::Feature::Download.allowed?(@watch_list, [:archive, :zip])

                get download_zip_watch_list_path(@watch_list), params: { serialize_format: { 'asset' => 1, 'json' => 1, 'xml' => 1 } }, headers: {
                  referer: watch_list_path(@watch_list)
                }

                assert_response :success
                assert_equal('application/zip', response.headers['Content-Type'])
              end

              test 'enable content collection and test zip download via downloads controller' do
                DataCycleCore.features[:serialize][:serializers][:asset] = true
                DataCycleCore.features[:serialize][:serializers][:json] = true
                DataCycleCore.features[:serialize][:serializers][:xml] = true
                DataCycleCore.features[:download][:downloader][:archive][:zip][:enabled] = true
                DataCycleCore.features[:download][:downloader][:archive][:zip][:watch_list][:enabled] = true
                DataCycleCore.features[:download][:downloader][:archive][:zip][:watch_list][:serializers] = {
                  asset: true,
                  json: true,
                  xml: true
                }

                assert DataCycleCore::Feature::Download.allowed?(@watch_list, [:archive, :zip])

                get "/downloads/watch_list_collections/#{@watch_list.id}", params: { serialize_format: 'asset, json, xml' }

                assert_response :success
                assert_equal('application/zip', response.headers['Content-Type'])
              end

              test 'downloads controller rejects watch list collections while zip is disabled' do
                assert_not DataCycleCore::Feature::Download.allowed?(@watch_list, [:archive, :zip])

                get "/downloads/watch_list_collections/#{@watch_list.id}", params: { serialize_format: 'gpx' }

                assert_equal(302, response.status)
              end

              test 'downloads controller zips an own watch list without download_zip and rejects a foreign one' do
                DataCycleCore.features[:serialize][:serializers][:asset] = true
                DataCycleCore.features[:download][:downloader][:archive][:zip][:enabled] = true
                DataCycleCore.features[:download][:downloader][:archive][:zip][:watch_list][:enabled] = true
                DataCycleCore.features[:download][:downloader][:archive][:zip][:watch_list][:serializers] = { asset: true }

                standard = DataCycleCore::User.where(email: 'download_standard@datacycle.at').first_or_create({
                  given_name: 'Standard',
                  family_name: 'Downloader',
                  password: Devise.friendly_token,
                  confirmed_at: 1.day.ago,
                  role_id: DataCycleCore::Role.find_by(name: 'standard')&.id
                })
                own_watch_list = DataCycleCore::WatchList.create!(full_path: 'Own Download List', user_id: standard.id)
                DataCycleCore::WatchListDataHash.find_or_create_by(watch_list_id: own_watch_list.id, thing_id: @image.id)

                assert_not DataCycleCore::Ability.new(standard).can?(:download_zip, own_watch_list)

                sign_out(@current_user)
                sign_in(standard)

                get "/downloads/watch_list_collections/#{own_watch_list.id}", params: { serialize_format: 'asset' }

                assert_response :success
                assert_equal('application/zip', response.headers['Content-Type'])

                get "/downloads/watch_list_collections/#{@watch_list.id}", params: { serialize_format: 'asset', reset: true }

                assert_equal(302, response.status)
                assert_predicate(@watch_list.watch_list_data_hashes, :exists?)
              end

              test 'downloads controller zips a shared watch list but resets it only with remove_item' do
                DataCycleCore.features[:serialize][:serializers][:asset] = true
                DataCycleCore.features[:download][:downloader][:archive][:zip][:enabled] = true
                DataCycleCore.features[:download][:downloader][:archive][:zip][:watch_list][:enabled] = true
                DataCycleCore.features[:download][:downloader][:archive][:zip][:watch_list][:serializers] = { asset: true }

                guest = User.find_by(email: 'guest@datacycle.at')
                shared_watch_list = DataCycleCore::WatchList.create!(full_path: 'Shared Download List', user_id: @current_user.id)
                DataCycleCore::WatchListDataHash.find_or_create_by(watch_list_id: shared_watch_list.id, thing_id: @image.id)
                shared_watch_list.shared_users << guest

                assert DataCycleCore::Ability.new(guest).can?(:read, shared_watch_list)
                assert_not DataCycleCore::Ability.new(guest).can?(:remove_item, shared_watch_list)

                sign_out(@current_user)
                sign_in(guest)

                get "/downloads/watch_list_collections/#{shared_watch_list.id}", params: { serialize_format: 'asset' }

                assert_response :success
                assert_equal('application/zip', response.headers['Content-Type'])

                get "/downloads/watch_list_collections/#{shared_watch_list.id}", params: { serialize_format: 'asset', reset: true }

                assert_equal(302, response.status)
                assert_predicate(shared_watch_list.watch_list_data_hashes, :exists?)
              end

              def teardown
                DataCycleCore.features[:serialize][:serializers] = @serialize_config[:serializers].deep_dup
                DataCycleCore.features[:download][:downloader] = @download_config[:downloader].deep_dup
                DataCycleCore::Feature::Serialize.reload
                DataCycleCore::Feature::Download.reload
              end
            end
          end
        end
      end
    end
  end
end
