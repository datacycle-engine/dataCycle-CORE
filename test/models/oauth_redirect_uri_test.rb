# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class OauthRedirectUriTest < DataCycleCore::TestCases::ActiveSupportTestCase
    test 'a loopback redirect uri may use plain http' do
      ['http://localhost:3000/callback', 'http://127.0.0.1:8080/callback', 'http://[::1]:8080/callback'].each do |redirect_uri|
        assert_predicate Doorkeeper::Application.new(name: 'Local Client', redirect_uri:), :valid?, redirect_uri
      end
    end

    test 'a redirect uri on any other host must use https' do
      application = Doorkeeper::Application.new(name: 'Remote Client', redirect_uri: 'http://example.org/callback')

      assert_not application.valid?
      assert application.errors.added?(:redirect_uri, :secured_uri)
    end
  end
end
