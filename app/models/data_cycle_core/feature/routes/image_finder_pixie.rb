# frozen_string_literal: true

module DataCycleCore
  module Feature
    module Routes
      # #47880: the frame of the imageFinderPixie under an image's detail view.
      module ImageFinderPixie
        # @param router [ActionDispatch::Routing::Mapper] router the route is drawn on
        def self.extend(router)
          router.instance_exec do
            get '/things/:id/similar_contents', action: :similar_contents, controller: 'things', as: 'similar_contents_thing'
          end
        end
      end
    end
  end
end
