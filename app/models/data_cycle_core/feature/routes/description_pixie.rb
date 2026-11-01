# frozen_string_literal: true

module DataCycleCore
  module Feature
    module Routes
      # Route of the descriptionPixie's text suggestion (DataCycleCore::Feature::DescriptionPixie).
      module DescriptionPixie
        # @param router [ActionDispatch::Routing::Mapper] router the route is drawn on
        def self.extend(router)
          router.instance_exec do
            # member route: the text is written from the stored data, so only an existing content
            # can be asked for one
            post '/things/:id/generate_description', action: :generate_description, controller: 'things', as: 'generate_description_thing'
          end
        end
      end
    end
  end
end
