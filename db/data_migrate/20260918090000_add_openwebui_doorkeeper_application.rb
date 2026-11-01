# frozen_string_literal: true

# [#51772] Registers the Open WebUI OAuth client on an instance that already runs, the way
# 20251201080844 did for Grafana. Both are upserted by one task now (DataCycleCore::OauthClient),
# which skips a client whose feature is disabled or whose environment is not set, so the guard only
# spares an instance without the AI cockpit the job.
class AddOpenwebuiDoorkeeperApplication < ActiveRecord::Migration[8.0]
  def up
    return unless DataCycleCore::Feature::AiCockpit.enabled?

    DataCycleCore::RunTaskJob.perform_later('dc:oauth:clients:upsert')
  end

  def down
  end
end
