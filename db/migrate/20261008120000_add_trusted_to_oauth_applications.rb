# frozen_string_literal: true

# Redmine #52008: an application marked trusted under /oauth/applications skips the consent screen.
class AddTrustedToOauthApplications < ActiveRecord::Migration[8.1]
  def up
    add_column :oauth_applications, :trusted, :boolean, default: false, null: false, if_not_exists: true
  end

  def down
    remove_column :oauth_applications, :trusted, if_exists: true
  end
end
