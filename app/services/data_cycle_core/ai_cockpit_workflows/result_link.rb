# frozen_string_literal: true

module DataCycleCore
  class AiCockpitWorkflows
    # The link a successful run left as its result, e.g. the draft of a newsletter it wrote, which the
    # card and the toast at the end of a run offer as the demo's "Entwurf öffnen": a workflow sets it
    # with $execution.customData.set('resultUrl', 'https://…'), and the link's text with
    # set('resultLabel', 'Entwurf öffnen'). Only an http or https address counts, so that no workflow
    # puts a javascript: link onto the page.
    module ResultLink
      # how long a card goes without its link after n8n failed to hand it out
      RETRY_AFTER = 5.minutes

      # @param custom_data [Hash{String => String}] as DataCycleCore::N8nPublicApi#execution_custom_data
      #   returns it
      # @return [Hash, nil] url, and label where the workflow set one; nil without a link
      def self.from(custom_data)
        url = custom_data['resultUrl'].to_s.strip
        uri = URI.parse(url)
        return unless uri.is_a?(URI::HTTP) && uri.host.present?

        { url:, label: custom_data['resultLabel'].to_s.strip.presence }.compact
      rescue URI::InvalidURIError
        nil
      end

      # The link the latest run of a workflow left, read once: n8n hands it out only with the run's whole
      # data, and a finished run no longer changes. The cache keeps one entry per workflow, which names
      # its run by id and start, so that a later run replaces it and an id n8n hands out anew after a reset
      # finds nothing. Where n8n fails at the read, e.g. at an execution too large to answer within the
      # timeout, the card goes without its link for RETRY_AFTER rather than the tile falling back to what
      # it read before (AiCockpitWorkflows#read).
      #
      # @param api [DataCycleCore::N8nPublicApi]
      # @param workflow_id [String]
      # @param execution_id [String]
      # @param started_at [ActiveSupport::TimeWithZone, String, nil] the run's start
      # @return [Hash, nil] as .from returns it
      def self.read(api, workflow_id, execution_id, started_at)
        key = "#{CACHE_KEY}/result_link/#{workflow_id}"
        run = [execution_id.to_s, Time.zone.parse(started_at.to_s)&.to_i]
        cached = Rails.cache.read(key)
        return cached[:link] if cached && cached[:run] == run

        link, expires_in = fetch(api, execution_id)
        Rails.cache.write(key, { run:, link: }, expires_in:)
        link
      end

      # @return [Array(Hash, ActiveSupport::Duration), Array(nil, ActiveSupport::Duration)] the link and how
      #   long it holds; a refused key renews itself (DataCycleCore::N8nPublicApiKey.use)
      def self.fetch(api, execution_id)
        [from(api.execution_custom_data(execution_id)), 30.days]
      rescue DataCycleCore::N8nPublicApi::Unauthorized
        raise
      rescue DataCycleCore::N8nPublicApi::NotFound
        [nil, 30.days]
      rescue DataCycleCore::N8nService::Error => e
        Rails.logger.warn("The result link of n8n execution #{execution_id} is unavailable: #{e.message}")
        [nil, RETRY_AFTER]
      end
      private_class_method :fetch
    end
  end
end
