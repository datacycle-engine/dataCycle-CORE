# frozen_string_literal: true

class AddMcpApiKeyToN8nAccounts < ActiveRecord::Migration[8.1]
  def change
    add_column :n8n_accounts, :mcp_api_key_ciphertext, :text
  end
end
