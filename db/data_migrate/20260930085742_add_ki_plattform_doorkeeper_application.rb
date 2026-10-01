# frozen_string_literal: true

class AddKiPlattformDoorkeeperApplication < ActiveRecord::Migration[8.1]
  # uncomment the following line to disable transactions
  # disable_ddl_transaction!

  def up
    return unless ENV['KI_PLATTFORM_OAUTH_CLIENT_ID'].present? && ENV['KI_PLATTFORM_OAUTH_CLIENT_SECRET'].present?

    DataCycleCore::RunTaskJob.perform_later('dc:oauth:clients:upsert_ki_plattform')
  end

  def down
  end
end
