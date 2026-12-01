# frozen_string_literal: true

module DataCycleCore
  module Feature
    module Routes
      # Routes of the compliancePixie (DataCycleCore::Feature::CompliancePixie).
      module CompliancePixie
        # @param router [ActionDispatch::Routing::Mapper] router the routes are drawn on
        def self.extend(router)
          router.instance_exec do
            # collection route: a field is also checked while its content is being created, so
            # there is not always a thing id to nest it under
            post '/things/compliance_check', action: :compliance_check, controller: 'things', as: 'compliance_check_things'
            get '/things/:id/compliance_pixie', action: :compliance_pixie, controller: 'things', as: 'compliance_pixie_thing'
            patch '/things/:id/compliance_apply', action: :compliance_apply, controller: 'things', as: 'compliance_apply_thing'
          end
        end
      end
    end
  end
end
