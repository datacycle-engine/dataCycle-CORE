# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Api
    module V1
      # GET /sync_api/v1/things/deleted lists the deleted contents by the id they had as things.
      class SyncApiDeletedTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
        before(:all) do
          @routes = Engine.routes
          content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'sync api deleted' })
          content.destroy_content
          @content_id = content.id
          @deleted_at = DataCycleCore::Thing::History.where(thing_id: @content_id).where.not(deleted_at: nil).pick(:deleted_at)
        end

        setup do
          sign_in(User.find_by(email: 'tester@datacycle.at'))
        end

        test 'a deleted content is listed with its thing id and deletion time' do
          get sync_api_v1_contents_deleted_path

          assert_response :success
          assert_includes response.parsed_body['@graph'], { 'id' => @content_id, 'deleted_at' => @deleted_at.as_json }
        end
      end
    end
  end
end
