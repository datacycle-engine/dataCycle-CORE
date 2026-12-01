# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Which workflows the start page runs, through whose starter, and how it follows a run
  # (AiCockpitWorkflows#run and #execution).
  class AiCockpitWorkflowRunsTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include DataCycleCore::AiCockpitTestHelper

    Fake = DataCycleCore::N8nPublicApiFake
    OWNER = N8N_OWNER_CREDENTIALS.first

    setup do
      @tester = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
      @starts = []
    end

    def runnable(id, project_id, **)
      Fake.workflow(id, project_id:, nodes: [Fake.schedule_trigger(disabled: true), Fake.called_trigger], **)
    end

    # Starts through the starters of n8n's logins, which answer with execution 42 unless the block
    # given fails.
    #
    # @param apis see AiCockpitTestHelper#with_n8n_logins
    def with_n8n(apis, as_owner: false, starter: nil)
      ability = DataCycleCore::Ability.new(@tester)
      start = lambda do |_api, project_id, workflow_id|
        @starts << [project_id, workflow_id]
        starter&.call
        '42'
      end

      DataCycleCore::N8nStarter.stub(:start, start) do
        DataCycleCore::Feature::AiCockpit.stub(:works_as_n8n_owner?, as_owner) do
          with_n8n_logins(apis) { yield AiCockpitWorkflows.new(@tester, ability) }
        end
      end
    end

    def own_account
      DataCycleCore::N8nAccount.create!(user: @tester, n8n_user_id: 'n8n-user-id', email: 'jane@example.com', password: 'Stored1Secret')
    end

    test 'a published workflow that other workflows may run is runnable, whether its schedule is paused or not' do
      runnable = ->(raw) { AiCockpitWorkflows::Card.from_n8n(raw, nil, now: Time.current).runnable }
      draft_only = Fake.workflow('w1', draft: true, nodes: [Fake.schedule_trigger, Fake.called_trigger])
      draft_only['activeVersion']['nodes'] = [Fake.schedule_trigger]

      assert runnable.call(runnable('w1', 'p'))
      assert runnable.call(Fake.workflow('w1', nodes: [Fake.schedule_trigger, Fake.called_trigger]))
      assert_not runnable.call(Fake.workflow('w1'))
      assert_not runnable.call(runnable('w1', 'p', published: false))
      assert_not runnable.call(draft_only)
      assert_not runnable.call(Fake.workflow('w1', nodes: [Fake.called_trigger.merge('disabled' => true)]))

      ['any', 'workflowsFromSameOwner', 'none', 'workflowsFromAList'].each do |policy|
        raw = runnable('w1', 'p').tap { |workflow| workflow['settings']['callerPolicy'] = policy }

        assert_equal policy.in?(['any', 'workflowsFromSameOwner']), runnable.call(raw), policy
      end
    end

    test "a member runs an own workflow with the own starter, and a shared one with the owner's" do
      own_account
      apis = {
        'jane@example.com' => Fake.new(workflows: [runnable('own1', 'project-jane@example.com')]),
        OWNER => Fake.new(workflows: [runnable('shared1', "project-#{OWNER}")])
      }

      runs = with_n8n(apis) { |workflows| [workflows.run('own1'), workflows.run('shared1')] }

      assert_equal [['project-jane@example.com', 'own1'], ["project-#{OWNER}", 'shared1']], @starts
      assert_equal [
        AiCockpitWorkflows::Run.new(workflow_id: 'own1', execution_id: '42', status: :running, own: true, result_link: nil),
        AiCockpitWorkflows::Run.new(workflow_id: 'shared1', execution_id: '42', status: :running, own: false, result_link: nil)
      ], runs
    end

    test 'whoever works in n8n as its owner runs the shared workflows, and opens their runs in n8n' do
      run = with_n8n({ OWNER => Fake.new(workflows: [runnable('shared1', "project-#{OWNER}")]) }, as_owner: true) { |workflows| workflows.run('shared1') }

      assert_equal [["project-#{OWNER}", 'shared1']], @starts
      assert run.own
    end

    # the owner's key sees every workflow of the instance, another member's among them
    test 'only a tagged, runnable workflow of a group runs' do
      own_account
      apis = {
        'jane@example.com' => Fake.new(workflows: [runnable('untagged', 'project-jane@example.com', tags: []), Fake.workflow('scheduled', project_id: 'project-jane@example.com')]),
        OWNER => Fake.new(workflows: [runnable('someone-elses', 'project-someone@example.com')])
      }

      with_n8n(apis) do |workflows|
        ['untagged', 'scheduled', 'someone-elses', 'missing'].each do |id|
          assert_raises(AiCockpitWorkflows::NotRunnable, id) { workflows.run(id) }
        end
      end

      assert_empty @starts
    end

    test 'a workflow does not start while it runs, and starts again as soon as it does not' do
      own_account
      workflow = runnable('own1', 'project-jane@example.com')
      busy = Fake.new(workflows: [workflow], running: [Fake.execution('9', 'own1', 'running', Time.current)])
      idle = Fake.new(workflows: [workflow])

      with_n8n({ 'jane@example.com' => busy }) do |workflows|
        assert_raises(AiCockpitWorkflows::AlreadyRunning) { workflows.run('own1') }
      end

      refused = -> { raise DataCycleCore::N8nService::Error, 'n8n answered the starter with 500: Error in workflow' }

      with_n8n({ 'jane@example.com' => idle }, starter: refused) do |workflows|
        assert_raises(DataCycleCore::N8nService::Error) { workflows.run('own1') }
      end

      # a run that ended a moment ago, e.g. within a second
      with_n8n({ 'jane@example.com' => idle }) do |workflows|
        2.times { workflows.run('own1') }
      end

      assert_equal 3, @starts.size
    end

    # what keeps two starts at the same moment, by one user or two, from both finding it not running
    test 'a start asks whether the workflow runs, and starts it, under the lock on the workflow' do
      own_account
      calls = []
      api = Fake.new(workflows: [runnable('own1', 'project-jane@example.com')])
      api.define_singleton_method(:running_execution) do |workflow_id|
        calls << [:running_execution, workflow_id]
        nil
      end
      one_at_a_time = lambda do |*lock, &block|
        calls << [:lock, *lock]
        block.call.tap { calls << :unlock }
      end

      DataCycleCore::ApplicationRecord.stub(:one_at_a_time, one_at_a_time) do
        with_n8n({ 'jane@example.com' => api }, starter: -> { calls << :start }) { |workflows| workflows.run('own1') }
      end

      assert_equal [[:lock, 'DataCycleCore::AiCockpitWorkflows#run', 'own1'], [:running_execution, 'own1'], :start, :unlock], calls
    end

    test "a run's status comes from its execution, which has to be one of the workflow's" do
      own_account
      api = Fake.new(
        workflows: [runnable('own1', 'project-jane@example.com'), runnable('own2', 'project-jane@example.com'), runnable('own3', 'project-jane@example.com')],
        executions: {
          'own1' => Fake.execution('42', 'own1', 'crashed', Time.current),
          'own2' => Fake.execution('43', 'own2', 'success', Time.current),
          'own3' => Fake.execution('45', 'own3', 'waiting', Time.current)
        },
        custom_data: { '42' => { 'resultUrl' => 'https://example.com/failed' }, '43' => { 'resultUrl' => 'https://example.com/drafts/43' } }
      )

      with_n8n({ 'jane@example.com' => api, OWNER => Fake.new }) do |workflows|
        assert_equal AiCockpitWorkflows::Run.new(workflow_id: 'own1', execution_id: '42', status: :error, own: true, result_link: nil), workflows.execution('own1', '42')
        # a successful run brings the result link its workflow set (AiCockpitWorkflows::ResultLink)
        assert_equal({ url: 'https://example.com/drafts/43' }, workflows.execution('own2', '43').result_link)
        assert_equal ['43'], api.custom_data_reads
        # which the card shows as running
        assert_equal :waiting, workflows.execution('own3', '45').status
        assert_raises(AiCockpitWorkflows::NotRunnable) { workflows.execution('own1', '43') }
        assert_raises(AiCockpitWorkflows::NotRunnable) { workflows.execution('own1', '44') }
        assert_raises(AiCockpitWorkflows::NotRunnable) { workflows.execution('elsewhere', '42') }
      end
    end
  end
end
