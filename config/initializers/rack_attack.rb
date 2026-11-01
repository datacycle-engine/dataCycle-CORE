# frozen_string_literal: true

# Brute-force protection for the login endpoints. Active in every environment
# (including test, which has dedicated coverage for the throttling behaviour).
#
# Rails routes more paths to the two logins than their plain ones: any format suffix
# (/users/sign_in.json, /api/v4/auth/login.xml) and, in the API, any api_subversion
# segment (/api/v4/x/auth/login). Slashes need no handling here, since Rack::Attack
# squeezes them and drops a trailing one the way the router does.
web_login_path = %r{\A/users/sign_in(?:\.[^/]+)?\z}
api_login_path = %r{\A/api/v4(?:/[^/]+)?/auth/login(?:\.[^/]+)?\z}

Rack::Attack.throttle('logins/ip', limit: 10, period: 60.seconds) do |req|
  req.ip if req.post? && (web_login_path.match?(req.path) || api_login_path.match?(req.path))
end

# Each login counts by the email it checks: Devise's sign in reads user[email], the API login
# EmailPasswordStrategy.credentials. ActionDispatch reads the params because Rack's own params
# leave out a JSON body, which is the format the API login documents.
Rack::Attack.throttle('logins/email', limit: 5, period: 60.seconds) do |req|
  next unless req.post?

  if web_login_path.match?(req.path)
    user = ActionDispatch::Request.new(req.env).params[:user]
    user[:email] if user.is_a?(Hash)
  elsif api_login_path.match?(req.path)
    DataCycleCore::EmailPasswordStrategy.credentials(ActionDispatch::Request.new(req.env)).first
  end
end

# API clients parse { errors: [{ detail: ... }] } and have nothing to show for rack-attack's default
# text/plain body, so a throttled login surfaces as an unknown error rather than as "too many
# attempts". Browser sign in keeps the plain text response.
Rack::Attack.throttled_responder = lambda do |req|
  match_data = req.env['rack.attack.match_data']
  retry_after = match_data[:period] - (match_data[:epoch_time] % match_data[:period])
  headers = { 'retry-after' => retry_after.to_s }

  next [429, headers.merge('content-type' => 'text/plain'), ["Retry later\n"]] unless req.path.start_with?('/api/')

  [
    429,
    headers.merge('content-type' => 'application/json'),
    [{ errors: [{ source: { pointer: req.path }, detail: 'too_many_requests' }] }.to_json]
  ]
end
