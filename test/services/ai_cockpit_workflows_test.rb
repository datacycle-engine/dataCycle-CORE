# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # What the start page shows of n8n's workflows and how it switches them (AiCockpitWorkflows), the
  # derivations after the aiCockpit prototype's derive.ts.
  class AiCockpitWorkflowsTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include DataCycleCore::AiCockpitTestHelper

    Fake = DataCycleCore::N8nPublicApiFake

    # Wednesday, 28 October 2026, 10:00 in Vienna
    NOW = Time.find_zone('Europe/Vienna').local(2026, 10, 28, 10)

    setup do
      @tester = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
      Rails.cache.clear
    end

    def card(raw, execution = nil)
      AiCockpitWorkflows::Card.from_n8n(raw, execution, now: NOW)
    end

    def schedule(rule)
      Fake.workflow('w1', nodes: [Fake.schedule_trigger(rule)])
    end

    # @param apis see AiCockpitTestHelper#with_n8n_logins
    def with_n8n(apis, as_owner: false)
      ability = DataCycleCore::Ability.new(@tester)

      DataCycleCore::Feature::AiCockpit.stub(:works_as_n8n_owner?, as_owner) do
        with_n8n_logins(apis) { yield AiCockpitWorkflows.new(@tester, ability) }
      end
    end

    def own_account
      DataCycleCore::N8nAccount.create!(user: @tester, n8n_user_id: 'n8n-user-id', email: 'jane@example.com', password: 'Stored1Secret')
    end

    test 'the trigger comes from a schedule n8n runs daily or on one weekday, and is a mere schedule otherwise' do
      assert_equal({ kind: :schedule, day: 1, hour: 7, minute: 0 }, card(schedule({ 'field' => 'weeks', 'triggerAtDay' => [1], 'triggerAtHour' => 7 })).trigger)
      assert_equal({ kind: :schedule, day: 0, hour: 7, minute: 0 }, card(schedule({ 'field' => 'weeks', 'triggerAtHour' => 7 })).trigger)
      assert_equal({ kind: :schedule, hour: 5, minute: 30 }, card(schedule({ 'triggerAtHour' => 5, 'triggerAtMinute' => 30 })).trigger)
      assert_equal({ kind: :schedule, hour: 0, minute: 0 }, card(schedule({ 'field' => 'days' })).trigger)
      assert_equal({ kind: :schedule }, card(schedule({ 'field' => 'days', 'daysInterval' => 2, 'triggerAtHour' => 5 })).trigger)
      assert_equal({ kind: :schedule }, card(schedule({ 'field' => 'weeks', 'triggerAtDay' => [1, 3], 'triggerAtHour' => 7 })).trigger)
      assert_equal({ kind: :schedule }, card(schedule({ 'field' => 'hours' })).trigger)
      assert_equal({ kind: :schedule }, card(schedule({ 'triggerAtHour' => '={{ 5 }}' })).trigger)
    end

    test 'a workflow without a schedule is started by an event, or only by hand and other workflows' do
      webhook = { 'type' => 'n8n-nodes-base.webhook', 'parameters' => {} }
      called = { 'type' => 'n8n-nodes-base.executeWorkflowTrigger', 'parameters' => {} }
      by_hand = { 'type' => 'n8n-nodes-base.manualTrigger', 'parameters' => {} }

      assert_equal({ kind: :event }, card(Fake.workflow('w1', nodes: [webhook, called])).trigger)
      assert_equal({ kind: :manual }, card(Fake.workflow('w1', nodes: [called, by_hand])).trigger)
      assert_nil card(Fake.workflow('w1', nodes: [called])).active
    end

    test 'a workflow is active while it is published and none of its triggers is paused, and runs next then' do
      assert_equal([true, Time.find_zone('Europe/Vienna').local(2026, 11, 2, 7)], card(Fake.workflow('w1')).then { |c| [c.active, c.next_run_at] })
      assert_equal([false, nil], card(Fake.workflow('w1', published: false)).then { |c| [c.active, c.next_run_at] })
      assert_equal([false, nil], card(Fake.workflow('w1', nodes: [Fake.schedule_trigger(disabled: true)])).then { |c| [c.active, c.next_run_at] })
    end

    test 'a paused schedule keeps its place among the cards, which its next run decides as if it ran' do
      active = card(Fake.workflow('w1'))

      assert_equal [active.activity_at] * 2, [card(Fake.workflow('w1', published: false)), card(Fake.workflow('w1', nodes: [Fake.schedule_trigger(disabled: true)]))].map(&:activity_at)
    end

    test 'the next run of a daily schedule is today until its time has passed' do
      assert_equal NOW.change(hour: 11), card(schedule({ 'triggerAtHour' => 11 })).next_run_at
      assert_equal NOW.change(hour: 9) + 1.day, card(schedule({ 'triggerAtHour' => 9 })).next_run_at
      assert_equal NOW + 7.days, card(schedule({ 'field' => 'weeks', 'triggerAtDay' => [3], 'triggerAtHour' => 10 })).next_run_at
      assert_equal Time.find_zone('Europe/Vienna').local(2026, 11, 1, 7), card(schedule({ 'field' => 'weeks', 'triggerAtHour' => 7 })).next_run_at
    end

    test 'the published version decides, not a draft with other triggers' do
      raw = Fake.workflow('w1', draft: true).merge('nodes' => [{ 'type' => 'n8n-nodes-base.webhook' }])

      assert_equal :schedule, card(raw).trigger[:kind]
    end

    test "n8n's execution statuses map to the card's" do
      statuses = ['success', 'error', 'crashed', 'new', 'running', 'waiting', 'canceled', 'unknown'].map do |status|
        card(Fake.workflow('w1'), Fake.execution('7', 'w1', status, NOW)).last_execution[:status]
      end

      assert_equal [:success, :error, :error, :running, :running, :running, :canceled, :unknown], statuses
    end

    test 'a member sees the own workflows and the shared ones, failed ones first, then by their latest activity, and paused ones fail for nothing' do
      own_account
      own = Fake.new(
        workflows: [
          Fake.workflow('ran-yesterday', project_id: 'project-jane@example.com', nodes: []),
          Fake.workflow('failed', project_id: 'project-jane@example.com', nodes: []),
          Fake.workflow('paused', project_id: 'project-jane@example.com', published: false),
          Fake.workflow('untagged', project_id: 'project-jane@example.com', tags: [])
        ],
        executions: {
          'ran-yesterday' => Fake.execution('2', 'ran-yesterday', 'success', NOW - 1.day),
          'failed' => Fake.execution('1', 'failed', 'error', NOW - 2.days),
          'paused' => Fake.execution('3', 'paused', 'error', NOW - 3.days)
        }
      )
      shared = Fake.new(workflows: [Fake.workflow('weather', project_id: 'project-owner@example.com')])

      result = travel_to(NOW) { with_n8n({ 'jane@example.com' => own, 'owner@example.com' => shared }, &:read) }

      assert_not result.stale
      assert_equal([[:own, true, ['paused', 'failed', 'ran-yesterday']], [:shared, false, ['weather']]], result.groups.map { |group| [group.kind, group.own, group.cards.map(&:id)] })
      assert_equal 'Workflow paused, described', result.groups.first.cards.first.description
      assert_equal(['failed'], result.failures.map { |_group, card| card.id })
      assert_equal 'weather', result.next_run.id
    end

    test 'a running execution counts over the latest one that ended' do
      own_account
      own = Fake.new(
        workflows: [Fake.workflow('w1', project_id: 'project-jane@example.com')],
        executions: { 'w1' => Fake.execution('1', 'w1', 'error', NOW - 1.day) },
        running: [Fake.execution('2', 'w1', 'running', NOW - 1.minute)]
      )

      result = with_n8n({ 'jane@example.com' => own, 'owner@example.com' => Fake.new }, &:read)

      assert_equal({ id: '2', status: :running, started_at: NOW - 1.minute }, result.groups.first.cards.first.last_execution)
    end

    test 'only the first four cards of a group carry their description' do
      own_account
      own = Fake.new(workflows: (1..5).map { |i| Fake.workflow("w#{i}", project_id: 'project-jane@example.com') })

      cards = with_n8n({ 'jane@example.com' => own, 'owner@example.com' => Fake.new }, &:read).groups.first.cards

      assert_equal [4, 1], [cards.count(&:description), cards.count { |c| c.description.nil? }]
      assert_equal 4, AiCockpitWorkflows::Group.new(kind: :own, own: true, cards:).shown_cards.size
    end

    test 'a member without an n8n account has no own workflows yet, and the shared ones are read nonetheless' do
      result = with_n8n({ 'owner@example.com' => Fake.new(workflows: [Fake.workflow('weather', project_id: 'project-owner@example.com')]) }, &:read)

      assert_equal([[:own, []], [:shared, ['weather']]], result.groups.map { |group| [group.kind, group.cards.map(&:id)] })
    end

    test 'whoever works in n8n as its owner sees the shared workflows alone, and switches them' do
      result = with_n8n({ 'owner@example.com' => Fake.new(workflows: [Fake.workflow('weather', project_id: 'project-owner@example.com')]) }, as_owner: true, &:read)

      assert_equal([[:shared, true, ['weather']]], result.groups.map { |group| [group.kind, group.own, group.cards.map(&:id)] })
    end

    test 'while n8n does not answer, the groups last read come back stale, and without them the error' do
      own_account
      apis = { 'jane@example.com' => Fake.new(workflows: [Fake.workflow('w1', project_id: 'project-jane@example.com')]), 'owner@example.com' => Fake.new }

      assert_raises(DataCycleCore::N8nService::Error) { with_n8n({}, &:read) }

      read = with_n8n(apis, &:read)
      stale = with_n8n({}, &:read)

      assert stale.stale
      assert_equal read.fetched_at, stale.fetched_at
      assert_equal read.groups, stale.groups
    end

    test 'a workflow another workflow runs stays published with its triggers paused, and is published when switched on for the first time' do
      own_account
      nodes = [Fake.schedule_trigger, Fake.called_trigger]
      published = Fake.workflow('w1', project_id: 'project-jane@example.com', nodes:)
      unpublished = Fake.workflow('w2', project_id: 'project-jane@example.com', published: false, nodes: [Fake.schedule_trigger(disabled: true), Fake.called_trigger])
      api = Fake.new(workflows: [published, unpublished])

      with_n8n({ 'jane@example.com' => api }) do |workflows|
        assert_nil workflows.switch('w1', active: false)
        assert_nil workflows.switch('w2', active: true)
      end

      assert_equal [:update_workflow, :update_workflow, :publish_workflow], api.calls.map(&:first)
      assert_equal ['name', 'settings', 'staticData', 'connections', 'nodeGroups', 'nodes'], api.calls.first.last.keys
      assert_equal([[true, nil], [false, nil]], api.calls.values_at(0, 1).map { |call| call.last['nodes'].map { |node| node['disabled'] } })
    end

    test 'the published version decides how a pause goes, not a draft that dropped or added "When Executed by Another Workflow"' do
      own_account
      called = Fake.workflow('called', project_id: 'project-jane@example.com', draft: true, nodes: [Fake.schedule_trigger, Fake.called_trigger])
      called['nodes'] = [Fake.schedule_trigger]
      plain = Fake.workflow('plain', project_id: 'project-jane@example.com', draft: true)
      plain['nodes'] = [Fake.schedule_trigger, Fake.called_trigger]
      api = Fake.new(workflows: [called, plain])

      with_n8n({ 'jane@example.com' => api }) do |workflows|
        workflows.switch('called', active: false)
        workflows.switch('plain', active: false)
      end

      assert_equal([[:update_workflow, 'called'], [:save_draft, 'called'], [:unpublish_workflow, 'plain']], api.calls.map { |call| call.first(2) })
    end

    # n8n refuses a node group for a node the saved version lacks (400 "references node ID ... that does not exist")
    test 'a switch saves the published version with its triggers switched, which n8n publishes, and the draft with the same switch as a draft' do
      own_account
      workflow = Fake.workflow('w1', project_id: 'project-jane@example.com', draft: true, nodes: [Fake.schedule_trigger, Fake.called_trigger])
      workflow['activeVersion']['connections'] = { 'Schedule Trigger' => { 'main' => [[]] } }
      workflow['nodes'] = [*workflow['nodes'], { 'id' => 'n3', 'name' => 'Only in the draft', 'type' => 'n8n-nodes-base.set' }]
      workflow['nodeGroups'] = [{ 'id' => 'g1', 'name' => 'Draft group', 'nodeIds' => ['n3'] }]
      api = Fake.new(workflows: [workflow])

      with_n8n({ 'jane@example.com' => api }) { |workflows| workflows.switch('w1', active: false) }

      published, draft = api.calls

      assert_equal [:update_workflow, :save_draft], [published.first, draft.first]
      assert_equal([['Schedule Trigger', true], ['When Executed by Another Workflow', nil]], published.last['nodes'].map { |node| node.values_at('name', 'disabled') })
      assert_equal([{ 'Schedule Trigger' => { 'main' => [[]] } }, []], published.last.values_at('connections', 'nodeGroups'))
      assert_equal([['Schedule Trigger', true], ['When Executed by Another Workflow', nil], ['Only in the draft', nil]], draft.last['nodes'].map { |node| node.values_at('name', 'disabled') })
      assert_equal([{}, workflow['nodeGroups']], draft.last.values_at('connections', 'nodeGroups'))
    end

    # the editor saves a draft with the triggers on again, which does not publish it
    test 'switched on, a published version with paused triggers gets them on, while its draft stays a draft' do
      own_account
      workflow = Fake.workflow('w1', project_id: 'project-jane@example.com', draft: true, nodes: [Fake.schedule_trigger, Fake.called_trigger])
      workflow['activeVersion']['nodes'] = [Fake.schedule_trigger(disabled: true), Fake.called_trigger]
      api = Fake.new(workflows: [workflow])

      with_n8n({ 'jane@example.com' => api }) { |workflows| workflows.switch('w1', active: true) }

      assert_equal([[:update_workflow, [false, nil]], [:save_draft, [false, nil]]], api.calls.map { |name, _id, attributes| [name, attributes['nodes'].pluck('disabled')] })
    end

    # n8n keeps no workflow published without an active trigger
    test 'any other workflow is unpublished to pause it, and switched on publishes the version the pause took offline, or else the latest' do
      own_account
      api = Fake.new(workflows: [
                       Fake.workflow('published', project_id: 'project-jane@example.com', draft: true),
                       Fake.workflow('paused', project_id: 'project-jane@example.com', published: false)
                     ])

      with_n8n({ 'jane@example.com' => api }) do |workflows|
        assert_equal 'version-published', workflows.switch('published', active: false)
        assert_nil workflows.switch('paused', active: true)
        assert_nil workflows.switch('paused', active: true, version_id: 'version-paused-before')
        workflows.switch('paused', active: false)
      end

      assert_equal [[:unpublish_workflow, 'published'], [:publish_workflow, 'paused', nil], [:publish_workflow, 'paused', 'version-paused-before']], api.calls
    end

    test 'a switch to the state the published version has already changes nothing' do
      own_account
      api = Fake.new(workflows: [
                       Fake.workflow('active', project_id: 'project-jane@example.com', draft: true),
                       Fake.workflow('paused', project_id: 'project-jane@example.com', published: false)
                     ])

      with_n8n({ 'jane@example.com' => api }) do |workflows|
        workflows.switch('active', active: true)
        workflows.switch('paused', active: false)
      end

      assert_empty api.calls
    end

    test 'only a tagged workflow with triggers in the own project switches' do
      own_account
      api = Fake.new(workflows: [
                       Fake.workflow('untagged', project_id: 'project-jane@example.com', tags: []),
                       Fake.workflow('elsewhere', project_id: 'project-someone-else'),
                       Fake.workflow('by-hand', project_id: 'project-jane@example.com', nodes: []),
                       Fake.workflow('on-failure', project_id: 'project-jane@example.com', nodes: [{ 'type' => 'n8n-nodes-base.errorTrigger' }])
                     ])

      with_n8n({ 'jane@example.com' => api }) do |workflows|
        ['untagged', 'elsewhere', 'by-hand', 'on-failure', 'missing'].each do |id|
          assert_raises(AiCockpitWorkflows::NotSwitchable, id) { workflows.switch(id, active: false) }
        end
      end

      assert_empty api.calls
    end

    test 'a member switches with the own key, never with the owner one' do
      owner_api = Fake.new(workflows: [Fake.workflow('weather', project_id: 'project-owner@example.com')])

      with_n8n({ 'owner@example.com' => owner_api }) do |workflows|
        assert_raises(AiCockpitWorkflows::NotSwitchable) { workflows.switch('weather', active: false) }
      end

      with_n8n({ 'owner@example.com' => owner_api }, as_owner: true) { |workflows| workflows.switch('weather', active: false) }

      assert_equal [[:unpublish_workflow, 'weather']], owner_api.calls
    end
  end
end
