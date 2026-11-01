# frozen_string_literal: true

module DataCycleCore
  module Oauth
    # The authorization is a step of the sign-in, so its pages show in the sign-in card like users#consent.
    # Every view it renders is replaced: doorkeeper's own markup would sit dark on the card's dark background.
    class AuthorizationsController < Doorkeeper::AuthorizationsController
      include DataCycleCore::ErrorHandler

      layout 'data_cycle_core/devise'
    end
  end
end
