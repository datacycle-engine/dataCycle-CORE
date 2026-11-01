# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Feature
    module Concerns
      # The text both text pixies write into an editor (imageDescriptionPixie, descriptionPixie).
      class TextSuggestionTest < DataCycleCore::TestCases::ActiveSupportTestCase
        DESCRIPTION_PIXIE = DataCycleCore::Feature::DescriptionPixie
        IMAGE_DESCRIPTION_PIXIE = DataCycleCore::Feature::ImageDescriptionPixie

        test 'a suggestion for a rich text editor is escaped, its paragraphs kept apart' do
          # the editor pastes it as HTML, and the entities a service sent are decoded on the way
          assert_equal '<p>Berg &amp; Tal</p><p>Im Sommer &lt;offen&gt;</p>', DESCRIPTION_PIXIE.editor_text("Berg &amp; Tal\n\n  \nIm Sommer &lt;offen&gt;", RICH_TEXT)
          assert_equal '<p>Eine Zeile, umbrochen</p>', DESCRIPTION_PIXIE.editor_text("Eine Zeile,\numbrochen", RICH_TEXT)
          # an answer in HTML keeps its paragraphs as well, rather than running them together
          assert_equal '<p>Berg</p><p>Tal</p>', DESCRIPTION_PIXIE.editor_text('<p>Berg</p><p>Tal</p>', RICH_TEXT)
          assert_equal '<p>&lt;img src=x onerror=&quot;alert(1)&quot;&gt;Lavendel</p>', IMAGE_DESCRIPTION_PIXIE.editor_text('&lt;img src=x onerror="alert(1)"&gt;Lavendel', RICH_TEXT)
        end

        test 'a suggestion for a plain field is one line' do
          assert_equal 'Berg & Tal Im Sommer', DESCRIPTION_PIXIE.editor_text("Berg &amp; Tal\n\nIm Sommer", { 'type' => 'string' })
          assert_nil DESCRIPTION_PIXIE.editor_text(' ', RICH_TEXT)
          assert_nil DESCRIPTION_PIXIE.editor_text('<br>', nil)
        end
      end
    end
  end
end
