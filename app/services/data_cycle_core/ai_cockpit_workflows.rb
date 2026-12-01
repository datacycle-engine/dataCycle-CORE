# frozen_string_literal: true

module DataCycleCore
  # The workflows of the AI cockpit's start page (DataCycleCore::AiCockpitController): those with the
  # tag Feature::AiCockpit.n8n_tag, read and switched through n8n's public API.
  #
  # A member sees two groups: :own, the workflows of the member's own project in n8n, which the
  # member switches, and :shared, those of the instance owner's project, which the member can neither
  # open nor switch in n8n (its community edition shares nothing between users). Whoever works in n8n
  # as its owner (Feature::AiCockpit.works_as_n8n_owner?) has no project of their own and sees :shared
  # alone, as their own. Both groups run their workflows, each through its login's starter
  # (DataCycleCore::N8nStarter), so a shared workflow runs with the owner's credentials.
  class AiCockpitWorkflows
    CARDS_PER_GROUP = 4
    # the last groups read, for while n8n does not answer; v2 changes with the shape of what is cached
    CACHE_KEY = 'data_cycle_core/ai_cockpit_workflows/v2'

    # the workflow is not one the user may switch, or does not exist
    class NotSwitchable < StandardError; end
    # the workflow is not one the user may run, or does not exist, or the execution is none of it
    class NotRunnable < StandardError; end
    # the workflow runs
    class AlreadyRunning < StandardError; end

    # own: whether the user works in n8n as the login the workflows belong to, and so switches them
    # and opens them there; cards are all of the group's workflows, the first CARDS_PER_GROUP of them
    # the ones shown, which carry their description (Card#standing), each part in the order of
    # Card#rank
    Group = Data.define(:kind, :own, :cards) do
      # :nodoc:
      def shown_cards
        cards.first(CARDS_PER_GROUP)
      end
    end

    # An execution the start page began: status as Card#last_execution has it, but :waiting apart from
    # :running for one that waits on a Wait node or a form, maybe for days, which
    # javascripts/ai_cockpit/workflow_runs.js stops following; own, the group's (Group#own), whether
    # the user opens it in n8n; result_link, the link a successful run left (ResultLink), else nil
    Run = Data.define(:workflow_id, :execution_id, :status, :own, :result_link)

    # stale: n8n did not answer, and the groups are the last ones read, as of fetched_at
    Result = Data.define(:groups, :fetched_at, :stale) do
      # :nodoc:
      def empty?
        groups.all? { |group| group.cards.empty? }
      end

      # @return [Card, nil] the card that runs next on its schedule
      def next_run
        groups.flat_map(&:cards).select(&:next_run_at).min_by(&:next_run_at)
      end

      # @param now [ActiveSupport::TimeWithZone]
      # @return [Array<Briefing::Sentence>] none for the groups last read while n8n does not answer
      def briefing(now: Time.zone.now)
        stale ? [] : Briefing.new(groups.flat_map(&:cards), now:).sentences
      end

      # @return [Boolean] whether the card is among those its group shows
      def shown?(card)
        groups.any? { |group| group.shown_cards.include?(card) }
      end
    end

    # @param user [DataCycleCore::User]
    # @param ability [DataCycleCore::Ability]
    def initialize(user, ability)
      @user = user
      @works_as_owner = DataCycleCore::Feature::AiCockpit.works_as_n8n_owner?(ability)
    end

    # @return [Result] the stale groups last read while n8n does not answer
    # @raise [DataCycleCore::N8nService::Error] while n8n does not answer and nothing was read before
    def read
      groups = logins.map { |kind, credentials, own| Group.new(kind:, own:, cards: credentials ? cards(credentials) : []) }
      Result.new(groups:, fetched_at: Time.current, stale: false).tap { |result| remember(result) }
    rescue DataCycleCore::N8nService::Error => e
      Rails.logger.warn("The workflows of user #{@user.id} are unavailable: #{e.message}")
      remembered || raise
    end

    # Switches the triggers of a workflow on or off as its published version has them, leaving a draft
    # unpublished. A workflow that another workflow runs ("When Executed by Another Workflow") stays
    # published with its triggers paused, so that it still runs that way (decision 72 of the aiCockpit
    # prototype). n8n keeps no other workflow published without an active trigger, so pausing one of
    # those unpublishes it, and switching it on publishes the version the pause took offline where
    # "Rückgängig" names it, or else the latest, as n8n's own publish does.
    #
    # @param workflow_id [String]
    # @param active [Boolean]
    # @param version_id [String, nil] the version a pause took offline, which switching on publishes
    # @return [String, nil] the version a pause took offline by unpublishing the workflow
    # @raise [NotSwitchable] for a workflow the user may not switch
    def switch(workflow_id, active:, version_id: nil)
      credentials = @works_as_owner ? DataCycleCore::Feature::AiCockpit.n8n_owner_credentials : own_credentials
      raise NotSwitchable if credentials.nil?

      DataCycleCore::N8nPublicApiKey.use(*credentials) do |api, project_id|
        workflow = switchable_workflow(api, workflow_id, project_id)
        next if Card.from_n8n(workflow, nil, now: Time.current).active == active

        if workflow['activeVersionId'].blank?
          publish(api, workflow, version_id)
        elsif active || Card.run_by_workflows?(workflow)
          republish_with_triggers(api, workflow, active)
        else
          api.unpublish_workflow(workflow['id'])
          next workflow['activeVersionId']
        end

        nil
      end
    end

    # Runs the workflow through the starter of the login whose group it belongs to: a member's own
    # workflow with the member's, a shared one with the owner's. Two starts at the same moment, by one
    # user or two, would both find the workflow not running: under the lock on the workflow, the
    # second one finds the execution the first began, which n8n 2.45.4 marks running before the
    # starter answers (startExecution in workflow-execute-additional-data.js).
    #
    # @param workflow_id [String]
    # @return [Run]
    # @raise [NotRunnable] for a workflow the user may not run
    # @raise [AlreadyRunning] while it runs
    def run(workflow_id)
      in_group_of(workflow_id) do |api, project_id, workflow, own|
        raise NotRunnable unless Card.runnable?(workflow)

        execution_id = DataCycleCore::ApplicationRecord.one_at_a_time("#{self.class.name}#run", workflow_id) do
          raise AlreadyRunning if api.running_execution(workflow_id)

          DataCycleCore::N8nStarter.start(api, project_id, workflow_id)
        end
        Run.new(workflow_id:, execution_id:, status: :running, own:, result_link: nil)
      end
    end

    # @param workflow_id [String]
    # @param execution_id [String] an execution #run began
    # @return [Run]
    # @raise [NotRunnable] for a workflow the user may not run, or an execution of another workflow
    def execution(workflow_id, execution_id)
      in_group_of(workflow_id) do |api, _project_id, _workflow, own|
        execution = api.execution(execution_id)
        raise NotRunnable unless execution['workflowId'] == workflow_id

        status = execution['status'] == 'waiting' ? :waiting : Card.status_of(execution['status'])
        result_link = ResultLink.read(api, workflow_id, execution['id'], execution['startedAt']) if status == :success
        Run.new(workflow_id:, execution_id: execution['id'].to_s, status:, own:, result_link:)
      rescue DataCycleCore::N8nPublicApi::NotFound
        raise NotRunnable
      end
    end

    private

    # @return [Array<Array(Symbol, Array(String, String), Boolean)>] kind, n8n login and whether the
    #   user works as that login, per group; the login is nil for a member without an n8n account yet
    def logins
      owner = DataCycleCore::Feature::AiCockpit.n8n_owner_credentials
      return [[:shared, owner, true]] if @works_as_owner

      [[:own, own_credentials, true], [:shared, owner, false]]
    end

    def own_credentials
      account = DataCycleCore::N8nAccount.find_by(user: @user)
      [account.email, account.password] if account
    end

    # The executions running now come with one request for the whole project, as n8n leaves them out
    # of each workflow's latest one (N8nPublicApi#latest_execution).
    #
    # @return [Array<Card>]
    def cards(credentials)
      DataCycleCore::N8nPublicApiKey.use(*credentials) do |api, project_id|
        now = Time.current
        running = api.running_executions(project_id).group_by { |execution| execution['workflowId'] }.transform_values(&:first)
        cards = api.workflows(project_id, DataCycleCore::Feature::AiCockpit.n8n_tag)
          .map { |workflow| Card.from_n8n(workflow, running[workflow['id']] || api.latest_execution(workflow['id']), now:) }
          .sort_by { |card| [card.standing, -card.activity_at] }
        shown = cards.first(CARDS_PER_GROUP).map { |card| shown_card(api, card) }

        by_rank(shown) + by_rank(cards.drop(CARDS_PER_GROUP))
      end
    end

    # A card the group shows, with what the list of workflows leaves out: the description, and the link
    # its latest run left where that succeeded.
    def shown_card(api, card)
      execution = card.last_execution
      if execution&.dig(:status) == :success
        result_link = ResultLink.read(api, card.id, execution[:id], execution[:started_at])
        execution = execution.merge(result_link:) if result_link
      end
      card.with(description: api.workflow(card.id)['description'].presence, last_execution: execution)
    end

    # @return [Array<Card>] failed, running, switched on, run by hand and paused, each by its latest activity
    def by_rank(cards)
      cards.sort_by { |card| [card.rank, -card.activity_at] }
    end

    # Publishes a workflow that has no published version: the version a pause took offline, or else
    # the latest, saved with its triggers on first where the editor left one off.
    def publish(api, workflow, version_id)
      return api.publish_workflow(workflow['id'], version_id:) if version_id

      api.update_workflow(workflow['id'], with_triggers(workflow, workflow, true)) if workflow['nodes'].any? { |node| Card.trigger_node?(node) && node['disabled'] }
      api.publish_workflow(workflow['id'])
    end

    # Saves the published version with its triggers switched, which n8n publishes at once and which
    # replaces the draft, and then the draft with the same switch, as a draft again where it differed.
    # Should that second save fail, the draft is left only in n8n's version history, which n8n's
    # community edition prunes after 24 hours.
    def republish_with_triggers(api, workflow, active)
      api.update_workflow(workflow['id'], with_triggers(workflow, workflow['activeVersion'], active))
      return if workflow['versionId'] == workflow['activeVersionId']

      api.save_draft(workflow['id'], with_triggers(workflow, workflow, active))
    end

    # @param version [Hash] the workflow itself for its draft, its activeVersion for the published one
    # @return [Hash] what N8nPublicApi#update_workflow saves: the version's nodes with their triggers on
    #   or off, and its connections and node groups, which n8n would take from the draft otherwise
    def with_triggers(workflow, version, active)
      nodes = version['nodes'].map { |node| Card.trigger_node?(node) ? node.merge('disabled' => !active) : node }
      workflow.slice('name', 'settings', 'staticData').merge(version.slice('connections', 'nodeGroups'), 'nodes' => nodes)
    end

    # @return [Hash] the workflow as N8nPublicApi#workflow returns it
    def switchable_workflow(api, workflow_id, project_id)
      workflow = group_workflow(api, workflow_id, project_id)
      raise NotSwitchable if workflow.nil? || Card.from_n8n(workflow, nil, now: Time.current).active.nil?

      workflow
    end

    # Runs the block as the first login whose group holds the workflow, a member's own before the
    # shared ones.
    #
    # @yieldparam api [DataCycleCore::N8nPublicApi]
    # @yieldparam project_id [String] the login's personal project
    # @yieldparam workflow [Hash] as N8nPublicApi#workflow returns it
    # @yieldparam own [Boolean] the group's
    # @return [Object] what the block returns
    # @raise [NotRunnable] where no group holds the workflow
    def in_group_of(workflow_id)
      logins.each do |_kind, credentials, own|
        next if credentials.nil?

        found = DataCycleCore::N8nPublicApiKey.use(*credentials) do |api, project_id|
          workflow = group_workflow(api, workflow_id, project_id)
          [yield(api, project_id, workflow, own)] if workflow
        end
        return found.first if found
      end

      raise NotRunnable
    end

    # The owner's key reaches the workflows of every project, so the project is checked as well.
    #
    # @return [Hash, nil] the workflow as N8nPublicApi#workflow returns it, nil unless it carries the
    #   tag and belongs to the project
    def group_workflow(api, workflow_id, project_id)
      workflow = api.workflow(workflow_id)
      tagged = Array.wrap(workflow['tags']).any? { |tag| tag['name'] == DataCycleCore::Feature::AiCockpit.n8n_tag }
      owned = Array.wrap(workflow['shared']).any? { |share| share['projectId'] == project_id && share['role'] == 'workflow:owner' }
      workflow if tagged && owned
    rescue DataCycleCore::N8nPublicApi::NotFound
      nil
    end

    def cache_key
      "#{CACHE_KEY}/#{@user.id}"
    end

    # plain values only, so that a deploy that changes the classes cannot break what is cached
    def remember(result)
      groups = result.groups.map { |group| { kind: group.kind, own: group.own, cards: group.cards.map(&:to_h) } }
      Rails.cache.write(cache_key, { fetched_at: result.fetched_at, groups: }, expires_in: 7.days)
    end

    # @return [Result, nil]
    def remembered
      cached = Rails.cache.read(cache_key)
      return if cached.nil?

      groups = cached[:groups].map { |group| Group.new(kind: group[:kind], own: group[:own], cards: group[:cards].map { |card| Card.new(**card) }) }
      Result.new(groups:, fetched_at: cached[:fetched_at], stale: true)
    end
  end
end
