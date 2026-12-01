# frozen_string_literal: true

module DataCycleCore
  module Feature
    module Concerns
      # Shared by the pixies whose wand writes a text into an editor (imageDescriptionPixie,
      # descriptionPixie, the ai_lector gem's improvements): what they offer comes from an external
      # service.
      module TextSuggestion
        # paragraphs of a suggestion, which a rich text editor keeps apart
        PARAGRAPH = /\n\s*\n/

        # A suggestion the way the editor of +definition+ takes it. It comes from an external
        # service (PixieLens has answered with "<b>Lavendel</b>"), so its markup is removed here,
        # once, rather than trusted anywhere downstream (Utility::Sanitize::String.plain_text).
        #
        # A rich text editor pastes what it is given as HTML -- Quill sets it as the innerHTML of an
        # element in the page -- and the plain text has its entities decoded, so
        # "&lt;img src=x onerror=…&gt;" from a service would arrive there as markup that runs. For
        # one the text is therefore escaped, its paragraphs as <p> elements; a plain field takes it
        # as one line.
        #
        # @param value [String, nil] the service's answer
        # @param definition [Hash, nil] the attribute's definition
        # @return [String, nil] nil for an answer without text
        def editor_text(value, definition)
          text = DataCycleCore::Utility::Sanitize::String.plain_text(value, squish: false)
          return if text.blank?
          return text.squish unless definition&.dig('ui', 'edit', 'type') == 'text_editor'

          text.split(PARAGRAPH).filter_map { |paragraph|
            paragraph = paragraph.squish
            "<p>#{ERB::Util.html_escape(paragraph)}</p>" if paragraph.present?
          }.join
        end
      end
    end
  end
end
