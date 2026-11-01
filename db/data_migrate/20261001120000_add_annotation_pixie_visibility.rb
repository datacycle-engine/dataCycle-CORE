# frozen_string_literal: true

# [#47879] The annotationPixie offered the concept schemes ticked for the classificationPixie
# (content_classifier) until it got a visibility of its own. Ticking annotation_pixie wherever
# content_classifier is set keeps every tree it offered before; a project that wants the two apart
# unticks one of them afterwards.
#
# A standalone `rails db:migrate:data` can meet the schema before #41458's cut, where concept_schemes
# is a trigger-maintained projection of classification_tree_labels; the statement names whichever of
# the two owns the column, as 20260202111149_remove_compact_from_defaul_classification_visibilities.
class AddAnnotationPixieVisibility < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def up
    table = table_exists?(:classification_tree_labels) ? 'classification_tree_labels' : 'concept_schemes'

    updated = execute(<<~SQL.squish).cmd_tuples
      UPDATE #{table}
      SET visibility = array_append(visibility, 'annotation_pixie')
      WHERE visibility @> ARRAY['content_classifier']::varchar[]
        AND NOT visibility @> ARRAY['annotation_pixie']::varchar[];
    SQL

    say "added 'annotation_pixie' to #{updated} #{table} row(s)"
  end

  def down
  end
end
