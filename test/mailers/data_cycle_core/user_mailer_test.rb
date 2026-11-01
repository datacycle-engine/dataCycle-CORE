# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class UserMailerTest < DataCycleCore::TestCases::ActiveSupportTestCase
    test 'set_password_instructions links the password form with the token and names how long it is valid' do
      user = DataCycleCore::User.find_by(email: 'guest@datacycle.at')
      mail = DataCycleCore::UserMailer.set_password_instructions(user, 'set-password-token').message
      body = (mail.html_part || mail).body.decoded
      validity = I18n.t(
        'devise.mailer.set_password_instructions.validity',
        count: Devise.reset_password_within.in_hours.round,
        link: I18n.t('devise.shared.links.forgot_your_password', locale: user.ui_locale),
        locale: user.ui_locale
      )

      assert_equal [user.email], mail.to
      assert_equal I18n.t('devise.mailer.set_password_instructions.subject', locale: user.ui_locale), mail.subject
      assert_includes body, 'reset_password_token=set-password-token'
      assert_includes body, validity
    end
  end
end
