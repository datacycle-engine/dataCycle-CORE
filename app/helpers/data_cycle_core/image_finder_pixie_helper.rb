# frozen_string_literal: true

module DataCycleCore
  # The imageFinderPixie's tiles and its dashboard filters "Ähnlich zu" and "Bilder zu" (#47880).
  module ImageFinderPixieHelper
    # The score under a similar image, shaped like the one under a duplicate
    # (DuplicateCandidateHelper#duplicate_score_tag): the score in bold, its tooltip naming the
    # mechanism and the cosine distance, the unit duplicate_max_distance and similar_max_distance
    # are configured in.
    #
    # @param distance [Float] cosine distance to the image the list is shown under
    # @return [ActiveSupport::SafeBuffer]
    def similarity_score_tag(distance)
      score = DataCycleCore::EmbeddingSimilarity.score(distance)
      tooltip = safe_join(
        [
          safe_join(["#{t('feature.image_finder_pixie.score_method', locale: active_ui_locale)}:", tag.b(score)], ' '),
          t('feature.image_finder_pixie.distance', distance: number_with_precision(distance, precision: 3), locale: active_ui_locale)
        ],
        tag.br
      )

      tag.div(class: 'similarity-score') do
        safe_join(["#{t('feature.image_finder_pixie.score', locale: active_ui_locale)}:", tag.b(score, data: { dc_tooltip: tooltip })], ' ')
      end
    end

    # The content a similar_to filter value names, for its "Ähnlich zu" row and its chip - only where
    # the viewer may see it: the open form rebuilds the chip straight from a request
    # (ApplicationController#add_tag_group), which no other check has seen.
    #
    # @param value [Hash, nil] a similar_to filter value
    # @return [String, nil] the id of that content; nil where the value names none, or one the viewer
    #   may not see
    def visible_similarity_source_id(value)
      source = DataCycleCore::EmbeddingSimilarity.normalized_value(value)
      return if source.nil? || source['thing'].blank?

      source['thing'] if DataCycleCore::StoredFilter.similarity_source_visible?(source, current_user)
    end

    # The option the picker of an "Ähnlich zu" row opens with: its image, or the refusal the chip
    # names for one the viewer may not see. Submitted again with any other filter changed, a refused
    # row keeps finding nothing - an empty picker would drop the filter and list everything else.
    #
    # @param value [Hash, nil] the row's similar_to filter value
    # @return [ActiveSupport::SafeBuffer, nil] nil where the value names no content
    def similarity_source_options(value)
      source_id = visible_similarity_source_id(value)
      return thing_values_to_options([source_id]) if source_id.present?
      return if DataCycleCore::EmbeddingSimilarity.normalized_value(value)&.[]('thing').blank?

      refused = DataCycleCore::StoredFilterExtensions::SimilaritySources::REFUSED_SOURCE['thing']
      options_for_select([[t('filter.similar_to_unavailable', locale: active_ui_locale), refused]], refused)
    end

    # The space and bounds a similarity row carries: its value's own, as every row writes its value
    # back. A saved search's first page and its count run on the search as saved
    # (FilterConcern#get_filtered_results), its next pages on the rows the form posts
    # (DashboardPagination); with the bounds of today, a recalibrated space would page through other
    # images than it counted. A value without a space - a new row, a refused one - takes +defaults+.
    #
    # @param value [Hash, nil] the row's similar_to filter value
    # @param defaults [Hash, nil] those of "Ähnliche Bilder" for an "Ähnlich zu" row
    #   (Feature::ImageFinderPixie.similar_to_bounds), those of a term for a "Bilder zu" row
    #   (Feature::ImageFinderPixie.query_bounds)
    # @return [Hash{String => Object}] external_system, min_distance and max_distance, as far as given
    def similarity_filter_bounds(value, defaults = DataCycleCore::Feature::ImageFinderPixie.similar_to_bounds)
      source = DataCycleCore::EmbeddingSimilarity.normalized_value(value).to_h
      return source.slice('external_system', 'min_distance', 'max_distance') if source['external_system'].present?

      defaults.to_h
    end

    # @param value [Hash, nil] a similar_to filter value
    # @return [String, nil] its search term, for the "Bilder zu" row and its chip
    def similarity_query(value)
      query = DataCycleCore::EmbeddingSimilarity.normalized_value(value)&.[]('query')
      query if query.is_a?(::String)
    end
  end
end
