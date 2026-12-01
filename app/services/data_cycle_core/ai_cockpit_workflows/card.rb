# frozen_string_literal: true

module DataCycleCore
  class AiCockpitWorkflows
    # A workflow as a card of the start page, derived the way the aiCockpit prototype derives it
    # (innoex/ai/aicockpit, apps/bff/src/workflows/derive.ts). Everything is read from the version that
    # runs: the published one, the draft only while nothing is published.
    #
    # trigger is a Hash: kind (:schedule, :event or :manual), and for a schedule n8n runs daily or on
    # one weekday, hour and minute, plus day (0 = Sunday) for the weekly one. active is nil without a
    # trigger to switch. runnable says whether the start page runs the workflow
    # (DataCycleCore::N8nStarter). scheduled_at is the schedule's next run, paused or not.
    # last_execution is a Hash of id, status (:success, :error, :running, :canceled or :unknown) and
    # started_at, nil before the first run; the cards a group shows add the result_link of a successful
    # run (ResultLink).
    Card = Data.define(:id, :name, :description, :trigger, :active, :runnable, :scheduled_at, :last_execution) do
      # the triggers the switch turns on and off; a workflow that only another workflow, a failing one
      # (n8n's TRIGGER_COUNT_EXCLUDED_NODES) or the editor starts has none
      def self.trigger_node?(node)
        type = node['type'].to_s
        return false if type.in?(['n8n-nodes-base.executeWorkflowTrigger', 'n8n-nodes-base.errorTrigger', 'n8n-nodes-base.manualTrigger'])

        type == 'n8n-nodes-base.webhook' || type.end_with?('Trigger')
      end

      # whether another workflow can run the workflow, which "When Executed by Another Workflow" allows
      #
      # @param raw [Hash] the workflow as DataCycleCore::N8nPublicApi#workflow returns it
      def self.run_by_workflows?(raw)
        nodes_that_run(raw).any? { |node| node['type'] == 'n8n-nodes-base.executeWorkflowTrigger' && !node['disabled'] }
      end

      # The starter runs a workflow as a sub-workflow, which takes "When Executed by Another Workflow"
      # in the published version: n8n runs no draft as a sub-workflow of a webhook's execution. Its
      # schedule may be paused, which leaves it published (AiCockpitWorkflows#switch). The caller
      # policies workflowsFromSameOwner, n8n's default for a workflow without one, and any let the
      # starter, a workflow of the same project, run it.
      #
      # @param raw [Hash] the workflow as DataCycleCore::N8nPublicApi#workflows returns it
      def self.runnable?(raw)
        raw['activeVersionId'].present? &&
          run_by_workflows?(raw) &&
          raw.dig('settings', 'callerPolicy').to_s.in?(['', 'workflowsFromSameOwner', 'any'])
      end

      # @param raw [Hash] the workflow as DataCycleCore::N8nPublicApi#workflows returns it
      # @param execution [Hash, nil] its running or else its latest execution
      # @param now [ActiveSupport::TimeWithZone]
      # @return [Card] without a description, which the list of workflows does not carry
      def self.from_n8n(raw, execution, now:)
        nodes = nodes_that_run(raw)
        trigger = trigger_of(nodes)
        active = trigger[:kind] == :manual ? nil : raw['activeVersionId'].present? && nodes.select { |node| trigger_node?(node) }.none? { |node| node['disabled'] }
        time_zone = ActiveSupport::TimeZone[raw.dig('settings', 'timezone').to_s] || Time.zone

        new(
          id: raw['id'],
          name: raw['name'],
          description: nil,
          trigger:,
          active:,
          runnable: runnable?(raw),
          scheduled_at: next_run(trigger, now.in_time_zone(time_zone)),
          last_execution: execution && { id: execution['id'].to_s, status: status_of(execution['status']), started_at: Time.zone.parse(execution['startedAt'].to_s) }
        )
      end

      # A pause leaves a schedule a schedule, so `disabled` does not count here. n8n leaves defaults out
      # of its JSON: a rule without `field` runs daily, one without an hour at 0, a weekly one without a
      # day on Sunday (ScheduleTrigger.node.js, triggerAtDay).
      def self.trigger_of(nodes)
        schedule = nodes.find { |node| node['type'] == 'n8n-nodes-base.scheduleTrigger' }
        return { kind: nodes.any? { |node| trigger_node?(node) } ? :event : :manual } if schedule.nil?

        rules = Array.wrap(schedule.dig('parameters', 'rule', 'interval'))
        rule = rules.first
        return { kind: :schedule } unless rules.one? && rule.is_a?(Hash)

        # an expression such as `={{ 5 }}` is no integer, and the card shows "Zeitplan" for it
        hour = Integer(rule.fetch('triggerAtHour', 0), exception: false)
        minute = Integer(rule.fetch('triggerAtMinute', 0), exception: false)
        return { kind: :schedule } unless hour&.between?(0, 23) && minute&.between?(0, 59)

        days = Array.wrap(rule.fetch('triggerAtDay', [0]))
        case rule.fetch('field', 'days')
        when 'days'
          return { kind: :schedule, hour:, minute: } if rule.fetch('daysInterval', 1) == 1
        when 'weeks'
          return { kind: :schedule, day: days.first.to_i, hour:, minute: } if rule.fetch('weeksInterval', 1) == 1 && days.one? && days.first.to_i.between?(0, 6)
        end

        { kind: :schedule }
      end

      # @param now [ActiveSupport::TimeWithZone] in the time zone the schedule runs in
      # @return [ActiveSupport::TimeWithZone, nil] nil for a schedule the card cannot read
      def self.next_run(trigger, now)
        return unless trigger[:kind] == :schedule && trigger.key?(:hour)

        run = now.change(hour: trigger[:hour], min: trigger[:minute])
        run += ((trigger[:day].to_i - run.wday) % 7).days if trigger.key?(:day)
        run += (trigger.key?(:day) ? 7 : 1).days if run <= now
        run
      end

      # @return [Array<Hash>] the nodes of the published version, those of the draft only while nothing
      #   is published
      def self.nodes_that_run(raw)
        (raw['activeVersionId'].present? && raw.dig('activeVersion', 'nodes')) || raw['nodes'] || []
      end
      private_class_method :nodes_that_run

      # @return [Symbol] n8n's new and waiting count as running, crashed as error
      def self.status_of(status)
        case status
        when 'success' then :success
        when 'error', 'crashed' then :error
        when 'new', 'running', 'waiting' then :running
        when 'canceled' then :canceled
        else :unknown
        end
      end

      # :nodoc:
      def failed?
        last_execution&.dig(:status) == :error
      end

      # :nodoc:
      def running?
        last_execution&.dig(:status) == :running
      end

      # The card's place among the cards of its group, after the prototype's ckSort: failed, running,
      # switched on, run by hand, paused.
      #
      # @return [Integer] 0 to 4
      def rank
        return 0 if failed?
        return 1 if running?
        return 2 if active

        active.nil? ? 3 : 4
      end

      # The card's place when its group cuts the cards it shows (CARDS_PER_GROUP): its #rank, except that
      # a paused workflow counts as switched on, so that a switch moves no card into or out of them.
      #
      # @return [Integer] 0 to 3
      def standing
        rank == 4 ? 2 : rank
      end

      # @return [ActiveSupport::TimeWithZone, nil] when the workflow runs next, nil while it is paused
      def next_run_at
        scheduled_at if active
      end

      # @return [Float] the latest of the last run and the one the schedule names next, by which the
      #   cards of one #rank or #standing are ordered; a paused schedule counts as well, so that a
      #   switch changes it no more than #standing
      def activity_at
        [last_execution&.dig(:started_at), scheduled_at].compact.max.to_f
      end
    end
  end
end
