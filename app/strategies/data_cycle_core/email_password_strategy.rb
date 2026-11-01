# frozen_string_literal: true

module DataCycleCore
  class EmailPasswordStrategy < BaseStrategy
    # every rejection but a lockout keeps this exact wording: API clients match on the string
    INVALID_CREDENTIALS_MESSAGE = 'invalid combination of email and password'
    LOCKED_MESSAGE = 'account_locked'

    # The email and password an API login carries: the body's, or basic auth when the body names
    # no email. Devise's own basic auth stays off, so the API login is the only route taking it.
    # The logins/email throttle in config/initializers/rack_attack.rb counts by this email too.
    #
    # Only strings count, since find_by(email: ['a@example.com']) would match as an IN list. Basic
    # auth decodes to binary, and invalid UTF-8 in it (\xFF@example.com) would raise
    # PG::CharacterNotInRepertoire in the user lookup, so it is scrubbed.
    #
    # @param request [ActionDispatch::Request]
    # @return [Array(String, String)] email and password, either possibly blank
    def self.credentials(request)
      body = request.params.values_at(:email, :password).map { |value| value if value.is_a?(String) }
      return body if body.first.present?

      basic_auth = Rack::Auth::Basic::Request.new(request.env)
      return body unless basic_auth.provided? && basic_auth.basic?

      basic_auth.credentials.map { |value| value.dup.force_encoding(Encoding::UTF_8).scrub }
    end

    def valid?
      warden_strategy? && email.present? && password.present?
    end

    def authenticate!
      user = User.find_by(email:)
      params[:iss].presence&.then { |i| request.env['data_cycle.feature.user_api.issuer'] = i }
      params[:original_iss].presence&.then { |i| request.env['data_cycle.feature.user_api.issuer'] = i }

      return fail!(INVALID_CREDENTIALS_MESSAGE) unless user
      return success!(user) if validate(user) { user.valid_password?(password) }

      # #validate already failed with devise's reason. A lockout has to survive as its own message -
      # reported as invalid credentials it is indistinguishable from a typo, so the user keeps
      # retrying and every attempt feeds the throttle that locked them out in the first place.
      fail!(message == :locked ? LOCKED_MESSAGE : INVALID_CREDENTIALS_MESSAGE)
    end

    def store?
      false
    end

    private

    def email
      credentials.first
    end

    def password
      credentials.last
    end

    def credentials
      @credentials ||= self.class.credentials(request)
    end
  end
end
