# frozen_string_literal: true

# Deleting a thing_templates row cascaded to every content of that template and to its histories.
# RESTRICT makes that delete fail while either still references the template; a renamed template
# still carries both along (ON UPDATE CASCADE).
class RestrictThingTemplateDeletion < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def up
    replace_template_foreign_keys(on_delete: :restrict)
  end

  def down
    replace_template_foreign_keys(on_delete: :cascade)
  end

  private

  # Each key is added NOT VALID and validated outside the swap's transaction: only VALIDATE
  # CONSTRAINT scans the whole table without blocking the writes `web` keeps making during a deploy.
  def replace_template_foreign_keys(on_delete:)
    [:things, :thing_histories].each do |table|
      transaction do
        remove_foreign_key table, :thing_templates, column: :template_name
        add_foreign_key table, :thing_templates, column: :template_name, primary_key: :template_name, on_update: :cascade, on_delete:, validate: false
      end

      validate_foreign_key table, :thing_templates, column: :template_name
    end
  end
end
