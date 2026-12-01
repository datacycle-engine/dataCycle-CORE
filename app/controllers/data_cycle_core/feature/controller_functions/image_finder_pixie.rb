# frozen_string_literal: true

module DataCycleCore
  module Feature
    module ControllerFunctions
      # #47880: the frame of the imageFinderPixie, a native Turbo frame that loads and authorizes its
      # own subject (see RemoteRenderGuard for why not a remote_render).
      #
      # A frame that has nothing to show - an image without a vector or without similar images, an
      # image space that cannot answer - renders empty rather than as a block with nothing in it,
      # and never breaks the page around it: the block is an addition to the detail view, not part
      # of it.
      #
      # Its links open what they name as anywhere in the backend, because the frame carries
      # data-turbo="false": Turbo follows a link inside a frame even with Drive off, so a tile would
      # load its content into the frame, find no frame of that id in it and - as a frame with
      # data-silent-errors (TurboFrameEvents) - empty the block instead of opening the content.
      module ImageFinderPixie
        extend ActiveSupport::Concern

        # "Ähnliche Bilder" under an image's detail view, each with its score for a system_admin. The
        # header counts all of them, asking the space again only where more may follow than the block
        # shows; "Weitere Ergebnisse" opens the dashboard on the rest.
        def similar_contents
          @content = DataCycleCore::Thing.find(params[:id])
          authorize!(:show, @content)
          raise CanCan::AccessDenied unless DataCycleCore::Feature::ImageFinderPixie.allowed?(@content)

          @contents = image_finder_answer([]) { DataCycleCore::Feature::ImageFinderPixie.similar_images(@content, current_user) }
          preload_watch_list_memberships(@contents)
          @total = @contents.size
          @total = image_finder_answer(@total) { DataCycleCore::Feature::ImageFinderPixie.similar_images_total(@content, current_user) } if @total >= DataCycleCore::Feature::ImageFinderPixie.similar_count
          @more_params = DataCycleCore::Feature::ImageFinderPixie.similar_images_dashboard_params(@content) if @total.to_i > @contents.size
          @distances = image_finder_answer({}) { DataCycleCore::Feature::ImageFinderPixie.distances_to(@content, @contents) } if can?(:show_similarity_score, DataCycleCore::Thing)

          render 'data_cycle_core/image_finder_pixie/similar_contents', layout: false
        end

        private

        # @param fallback [Object] what the frame shows when the image space cannot answer
        def image_finder_answer(fallback)
          yield
        rescue StandardError => e
          Rails.logger.error("[imageFinderPixie] #{action_name}: #{e.class}: #{e.message}")
          fallback
        end
      end
    end
  end
end
