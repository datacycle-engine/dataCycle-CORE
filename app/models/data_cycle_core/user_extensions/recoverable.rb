# frozen_string_literal: true

module DataCycleCore
  module UserExtensions
    # Extends Devise::Models::Recoverable with who may reset a password.
    module Recoverable
      extend ActiveSupport::Concern

      # external users sign in through their provider and have no password of their own
      def recoverable?
        !external?
      end

      # mails a user who has never signed in, like a new data link receiver, a link to set a password.
      # A still valid token is kept, so WKV's rake task, which creates one link per content, sends
      # one mail per receiver rather than one per link.
      #
      # Sent right away, as Devise sends its own token mails: it renders with the layout a flow set on
      # the user before creating the link, and the raw token never sits in a job's arguments, which
      # failed jobs keep and error reports carry. A relay error is only reported: the link is saved by
      # then, and "Passwort vergessen?" still sets a first password.
      def invite_to_set_password
        return if sign_in_count.positive? || !recoverable? || reset_password_period_valid?

        Rails.error.handle { send_devise_notification(:set_password_instructions, set_reset_password_token, {}) }
      end
    end
  end
end
