# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class InfoTest < ActionDispatch::IntegrationTest
    include Devise::Test::IntegrationHelpers
    include Engine.routes.url_helpers

    setup do
      @routes = Engine.routes
    end

    test 'info path always available' do
      get info_path

      assert_response :success
    end

    test 'redirect a guest, who may not open the backend, to their own user page' do
      logout
      guest = User.find_by(email: 'guest@datacycle.at')
      post user_session_path, params: {
        user: guest.attributes.merge(password: 'vdr5pmx@juv9BMJ6ujt')
      }

      assert_redirected_to user_path(guest)
      assert_equal I18n.t('devise.sessions.signed_in', locale: DataCycleCore.ui_locales.first), flash[:notice]
    end

    test 'redirect a user who may not open their own user page either to the unauthorized page' do
      logout
      no_permissions = Class.new { include CanCan::Ability }.new

      DataCycleCore::Ability.stub(:new, no_permissions) do
        post user_session_path, params: {
          user: User.find_by(email: 'guest@datacycle.at').attributes.merge(password: 'vdr5pmx@juv9BMJ6ujt')
        }
      end

      assert_redirected_to unauthorized_exception_path
    end
  end
end
