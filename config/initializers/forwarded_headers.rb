# frozen_string_literal: true

# dataCycle's proxies, traefik and datacycle-docker's nginx, name the client in X-Forwarded-For and
# leave a Forwarded header as the client sent it.
#
# Rack::Request has read Forwarded before X-Forwarded-* since Rack 3, and request.remote_ip has used
# that reading since Rails 8.1: `Forwarded: for=198.51.100.7` would choose the IP the login throttles
# in rack_attack.rb count, Devise records at sign in and the request log shows.
Rack::Request.forwarded_priority = [:x_forwarded]
