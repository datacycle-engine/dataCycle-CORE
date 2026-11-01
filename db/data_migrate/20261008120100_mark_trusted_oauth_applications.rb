# frozen_string_literal: true

# Redmine #52008: the consent dialog is now skipped for the applications marked trusted instead of the
# registry's clients and the client ids in oauth_trusted_client_ids.yml, whose core copy named the
# KI-Plattform. Marking the applications those rules let through keeps them skipping it.
class MarkTrustedOauthApplications < ActiveRecord::Migration[8.1]
  def up
    Doorkeeper::Application.where(uid: trusted_client_ids).update_all(trusted: true)
  end

  def down
  end

  private

  def trusted_client_ids
    [*DataCycleCore::OauthClient.list.map(&:uid), ENV['KI_PLATTFORM_OAUTH_CLIENT_ID'], *listed_client_ids].compact_blank
  end

  def listed_client_ids
    DataCycleCore.configuration_paths
      .flat_map { |path| [path.join('oauth_trusted_client_ids.yml'), path.join(Rails.env, 'oauth_trusted_client_ids.yml')] }
      .select(&:exist?)
      .flat_map { |path| Array.wrap(YAML.safe_load(ERB.new(path.read).result)) }
  end
end
