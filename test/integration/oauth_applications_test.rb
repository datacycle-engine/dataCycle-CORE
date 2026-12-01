# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class OauthApplicationsTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    setup do
      @user = oauth_admin
      sign_in(@user)
    end

    test 'the application list links every application' do
      application = create_application

      get oauth_applications_path

      assert_response :success
      assert_select 'td a[href=?]', oauth_application_path(application), text: application.name
    end

    test 'the authorized applications list the applications the user granted access to' do
      application = create_application
      Doorkeeper::AccessToken.create!(application:, resource_owner_id: @user.id)

      get oauth_authorized_applications_path

      assert_response :success
      assert_select 'td', text: application.name
    end

    test 'an application that fails validation lists its errors' do
      post oauth_applications_path, params: { doorkeeper_application: { name: '', redirect_uri: 'https://example.org/callback' } }

      assert_response :success
      assert_select '.callout.alert li'
    end

    test 'the application form offers the trusted flag' do
      get new_oauth_application_path

      assert_response :success
      assert_select 'input[type=checkbox][name=?]', 'doorkeeper_application[trusted]'
    end

    test 'an application is marked trusted when it is registered and unmarked when it is edited' do
      post oauth_applications_path, params: { doorkeeper_application: { name: 'Trusted Application', redirect_uri: 'https://example.org/callback', trusted: '1' } }
      application = Doorkeeper::Application.find_by!(name: 'Trusted Application')

      assert_predicate application, :trusted?

      patch oauth_application_path(application), params: { doorkeeper_application: { trusted: '0' } }

      assert_not_predicate application.reload, :trusted?
    end

    test 'the application page masks the secret' do
      application = create_application

      get oauth_application_path(application)

      assert_response :success
      assert_select 'input[type=password][value=?]', application.plaintext_secret
    end

    test 'the edit page leads back through the application to the list' do
      application = create_application

      get edit_oauth_application_path(application)

      assert_response :success
      assert_select '.breadcrumb a[href=?]', oauth_application_path(application)
      assert_select '.breadcrumb a[href=?]', oauth_applications_path
    end

    test 'a super admin may not manage applications, even with a Pixelpoint login' do
      sign_in(build_user_with_pixelpoint_login('super_admin'))

      get oauth_applications_path

      assert_redirected_to root_path
    end

    private

    def create_application
      Doorkeeper::Application.create!(name: 'Application', redirect_uri: 'https://example.org/callback')
    end

    # manage_oauth_apps asks for a system admin who signed in through pixelpoint_aad_v2
    def oauth_admin
      build_user_with_pixelpoint_login('system_admin')
    end
  end
end
