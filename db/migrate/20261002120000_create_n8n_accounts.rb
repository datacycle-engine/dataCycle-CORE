# frozen_string_literal: true

class CreateN8nAccounts < ActiveRecord::Migration[8.1]
  def change
    create_table :n8n_accounts, id: :uuid do |t|
      t.uuid :user_id, null: false, index: { unique: true }
      t.string :n8n_user_id, null: false
      t.string :email, null: false
      t.text :password_ciphertext, null: false
      t.timestamps
    end

    add_foreign_key :n8n_accounts, :users, on_delete: :cascade
  end
end
