# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Oauth
    # The consent screen lists each requested scope by its text under doorkeeper.scopes
    # (config/locales/doorkeeper.*.yml). A scope without one shows its humanized key instead, so the
    # user would be asked to grant "Mcp".
    class AuthorizationsScopeTextsTest < DataCycleCore::TestCases::ActiveSupportTestCase
      test 'every scope the server offers has a consent text in every ui locale' do
        missing = Doorkeeper.config.scopes.to_a.product(DataCycleCore.ui_locales).reject do |scope, locale|
          I18n.exists?("doorkeeper.scopes.#{scope}", locale)
        end

        assert_empty missing
      end
    end
  end
end
