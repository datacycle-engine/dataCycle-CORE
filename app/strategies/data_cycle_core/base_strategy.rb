# frozen_string_literal: true

module DataCycleCore
  class BaseStrategy < Warden::Strategies::Base
    def valid_strategy?
      routed_strategy.blank? || warden_strategy?
    end

    def warden_strategy?
      routed_strategy == self.class.name.demodulize.underscore.delete_suffix('_strategy')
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
