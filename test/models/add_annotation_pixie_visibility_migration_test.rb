# frozen_string_literal: true

require 'test_helper'
require DataCycleCore::Engine.root.join('db', 'data_migrate', '20261001120000_add_annotation_pixie_visibility')

module DataCycleCore
  # [#47879] The annotationPixie read the classificationPixie's content_classifier visibility until it
  # got one of its own, so every scheme ticked for the one is ticked for the other as well.
  class AddAnnotationPixieVisibilityMigrationTest < DataCycleCore::TestCases::ActiveSupportTestCase
    test 'a scheme ticked for the classificationPixie is ticked for the annotationPixie as well' do
      ticked, already, unticked = DataCycleCore::ConceptScheme.order(:name).limit(3).to_a
      ticked.update_columns(visibility: ['edit', 'content_classifier'])
      already.update_columns(visibility: ['content_classifier', 'annotation_pixie'])
      unticked.update_columns(visibility: ['edit'])

      AddAnnotationPixieVisibility.new.up

      assert_equal ['edit', 'content_classifier', 'annotation_pixie'], ticked.reload.visibility
      assert_equal ['content_classifier', 'annotation_pixie'], already.reload.visibility, 'expected no duplicate entry'
      assert_equal ['edit'], unticked.reload.visibility
    end
  end
end
