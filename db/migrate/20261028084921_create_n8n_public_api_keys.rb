# frozen_string_literal: true

class CreateN8nPublicApiKeys < ActiveRecord::Migration[8.1]
  def change
    create_table :n8n_public_api_keys, id: :uuid do |t|
      t.string :email, null: false, index: { unique: true }
      t.string :project_id, null: false
      t.text :api_key_ciphertext, null: false
      t.string :scopes, array: true, null: false, default: []
      t.timestamps
    end
  end
end
