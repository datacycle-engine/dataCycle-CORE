# frozen_string_literal: true

module DataCycleCore
  class BaseStrategy < Warden::Strategies::Base
    # @return [Symbol] the name Warden knows the strategy by, and the one a route's warden_strategy
    #   default gives, e.g. :email_password for EmailPasswordStrategy
    def self.warden_name
      name.demodulize.underscore.delete_suffix('_strategy').to_sym
    end

    def valid_strategy?
      routed_strategy.blank? || warden_strategy?
    end

    def warden_strategy?
      routed_strategy == self.class.warden_name.to_s
    end

    private

    # Only a route names the strategy, through its defaults (the API login route names
    # email_password). Read from params, a client could name email_password on any
    # authenticated route and have its password checked there, outside the login throttles
    # in config/initializers/rack_attack.rb.
    def routed_strategy
      request.path_parameters[:warden_strategy]
    end

    def validate(resource, &) # rubocop:disable Naming/PredicateMethod
      result = resource&.valid_for_authentication?(&)

      if result
        true
      else
        fail!(resource.unauthenticated_message) if resource
        false
      end
    end
  end
end
