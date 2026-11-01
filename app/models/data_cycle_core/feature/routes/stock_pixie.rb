# frozen_string_literal: true

module DataCycleCore
  module Feature
    module Routes
      # Routes of the stockPixie's preview and accept (DataCycleCore::Feature::StockPixie).
      module StockPixie
        # @param router [ActionDispatch::Routing::Mapper] router the routes are drawn on
        def self.extend(router)
          router.instance_exec do
            # member routes: the image is drawn from the stored data, so only an existing content
            # can be asked for one
            post '/things/:id/generate_stock_image', action: :generate_stock_image, controller: 'things', as: 'generate_stock_image_thing'
            post '/things/:id/accept_stock_image', action: :accept_stock_image, controller: 'things', as: 'accept_stock_image_thing'
          end
        end
      end
    end
  end
end
