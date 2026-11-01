# frozen_string_literal: true

# Redmine #52307: a scheme's editorial description, translated like a concept's. The history table needs
# it too, because delete_concept_schemes_to_histories_trigger_function copies the columns it has.
class AddDescriptionToConceptSchemes < ActiveRecord::Migration[8.1]
  def up
    add_column :concept_schemes, :description_i18n, :jsonb, default: {}, null: false, if_not_exists: true
    add_column :concept_scheme_histories, :description_i18n, :jsonb, default: {}, null: false, if_not_exists: true
  end

  def down
    remove_column :concept_scheme_histories, :description_i18n, if_exists: true
    remove_column :concept_schemes, :description_i18n, if_exists: true
  end
end
