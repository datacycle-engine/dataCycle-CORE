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

    # @param status [Symbol, nil] the last run's, nil before the first run
    def briefing_card(id, status = nil, started_at = nil, active: true)
      AiCockpitWorkflows::Card.new(
        id:, name: "Workflow #{id}", description: nil, trigger: { kind: :schedule }, active:, runnable: true, scheduled_at: nil,
        last_execution: status && { id: "e-#{id}", status:, started_at: }
      )
    end

    # @return [Array<Array>] kind, card id and count of each sentence
    def briefing(*cards, now: NOW, stale: false)
      result = AiCockpitWorkflows::Result.new(groups: [AiCockpitWorkflows::Group.new(kind: :own, own: true, cards:)], fetched_at: now, stale:)
      result.briefing(now:).map { |sentence| [sentence.kind, sentence.card&.id, sentence.count].compact }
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

    test 'a member sees the own workflows and the shared ones, failed ones first, then by their latest activity, and a paused one counts among the failures' do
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
      assert_equal(['ran-yesterday', 2], result.briefing(now: NOW).map { |sentence| sentence.card&.id || sentence.count })
      assert_equal 'weather', result.next_run.id
    end

    # the prototype's ckSort: failed, running, switched on, run by hand, paused, each by its latest activity
    test 'the cards come by their state: failed, running, switched on, run by hand, paused' do
      own_account
      orders = [['failed', 'running', 'active'], ['running', 'active', 'manual', 'paused']].map do |ids|
        workflows = {
          'failed' => Fake.workflow('failed', project_id: 'project-jane@example.com', nodes: []),
          'running' => Fake.workflow('running', project_id: 'project-jane@example.com', nodes: []),
          'active' => Fake.workflow('active', project_id: 'project-jane@example.com'),
          'manual' => Fake.workflow('manual', project_id: 'project-jane@example.com', nodes: []),
          'paused' => Fake.workflow('paused', project_id: 'project-jane@example.com', nodes: [Fake.schedule_trigger(disabled: true)])
        }.slice(*ids.reverse)
        own = Fake.new(
          workflows: workflows.values,
          executions: { 'failed' => Fake.execution('1', 'failed', 'error', NOW - 5.days), 'active' => Fake.execution('2', 'active', 'success', NOW - 1.hour) },
          running: [Fake.execution('3', 'running', 'running', NOW - 1.minute)]
        )

        result = travel_to(NOW) { with_n8n({ 'jane@example.com' => own, 'owner@example.com' => Fake.new }, &:read) }
        result.groups.first.cards.map(&:id)
      end

      assert_equal [['failed', 'running', 'active'], ['running', 'active', 'manual', 'paused']], orders
    end

    test 'a switch moves no card into or out of the four a group shows, as a paused one counts as switched on for them' do
      own_account
      # daily at 6:00 to 10:00, the latest next run first
      workflows = (1..5).map { |hour| Fake.workflow("w#{hour}", project_id: 'project-jane@example.com', nodes: [Fake.schedule_trigger({ 'triggerAtHour' => hour + 5 }, disabled: hour == 4)]) }

      group = travel_to(NOW) { with_n8n({ 'jane@example.com' => Fake.new(workflows:), 'owner@example.com' => Fake.new }, &:read) }.groups.first

      # w4 is paused: still shown, after the switched-on ones it is shown with; w1 stays cut
      assert_equal ['w5', 'w3', 'w2', 'w4'], group.shown_cards.map(&:id)
      assert_equal 'w1', group.cards.last.id
      assert_nil group.cards.last.description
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

    test 'a shown card whose latest run succeeded carries the result its workflow set in n8n, read once per execution' do
      own_account
      executions = {
        'w1' => Fake.execution('41', 'w1', 'success', NOW - 1.hour),
        'w2' => Fake.execution('42', 'w2', 'success', NOW - 2.hours),
        'w3' => Fake.execution('43', 'w3', 'error', NOW - 3.hours),
        'w4' => Fake.execution('44', 'w4', 'success', NOW - 4.hours),
        'w5' => Fake.execution('45', 'w5', 'success', NOW - 5.hours)
      }
      custom_data = {
        '41' => { 'resultUrl' => 'https://datacycle.example.com/things/1', 'resultLabel' => 'Entwurf öffnen' },
        '42' => { 'resultUrl' => 'javascript:alert(1)' },
        '43' => { 'resultUrl' => 'https://example.com/failed' },
        '44' => { 'resultUrl' => 'https://example.com/result' },
        '45' => { 'resultUrl' => 'https://example.com/not-shown' }
      }
      # run by hand, so that their runs alone order them: the failed one first, then the latest
      own = Fake.new(workflows: (1..5).map { |i| Fake.workflow("w#{i}", project_id: 'project-jane@example.com', nodes: []) }, executions:, custom_data:)
      apis = { 'jane@example.com' => own, 'owner@example.com' => Fake.new }

      cards = with_n8n(apis, &:read).groups.first.cards.to_h { |card| [card.id, card.last_execution[:result_link]] }
      with_n8n(apis, &:read)

      assert_equal({ url: 'https://datacycle.example.com/things/1', label: 'Entwurf öffnen' }, cards['w1'])
      assert_equal({ url: 'https://example.com/result' }, cards['w4'])
      assert_equal [nil, nil, nil], cards.values_at('w2', 'w3', 'w5')
      # neither the failed run nor the card beyond the four shown, and each other run once in two reads
      assert_equal ['41', '42', '44'], own.custom_data_reads.sort
    end

    test 'a result link counts with an http or https address alone, and its label is optional' do
      assert_equal({ url: 'https://example.com/a', label: 'Post öffnen' }, AiCockpitWorkflows::ResultLink.from({ 'resultUrl' => ' https://example.com/a ', 'resultLabel' => 'Post öffnen' }))
      assert_equal({ url: 'http://example.com/b' }, AiCockpitWorkflows::ResultLink.from({ 'resultUrl' => 'http://example.com/b', 'resultLabel' => ' ' }))

      [nil, '', 'javascript:alert(1)', 'ftp://example.com/c', '/things/1', 'https://', 'https://exa mple.com'].each do |url|
        assert_nil AiCockpitWorkflows::ResultLink.from({ 'resultUrl' => url }), url.inspect
      end
    end

    test 'a result link n8n fails to hand out leaves the card without it for a while, not the tile stale' do
      own_account
      own = Fake.new(
        workflows: [Fake.workflow('w1', project_id: 'project-jane@example.com', nodes: [])],
        executions: { 'w1' => Fake.execution('41', 'w1', 'success', NOW - 1.hour) },
        custom_data: { '41' => -> { raise DataCycleCore::N8nService::Error, 'n8n is unreachable: execution expired' } }
      )
      apis = { 'jane@example.com' => own, 'owner@example.com' => Fake.new }

      2.times do
        result = with_n8n(apis, &:read)

        assert_not result.stale
        assert_nil result.groups.first.cards.first.last_execution[:result_link]
      end
      # tried again only once the pause is over
      assert_equal ['41'], own.custom_data_reads

      travel(AiCockpitWorkflows::ResultLink::RETRY_AFTER + 1.minute) { with_n8n(apis, &:read) }

      assert_equal ['41', '41'], own.custom_data_reads
    end

    test "a workflow's result link is kept for its latest run alone, which an execution id n8n hands out anew does not reuse" do
      own_account
      workflow = Fake.workflow('w1', project_id: 'project-jane@example.com', nodes: [])
      first = Fake.new(workflows: [workflow], executions: { 'w1' => Fake.execution('41', 'w1', 'success', NOW - 1.hour) }, custom_data: { '41' => { 'resultUrl' => 'https://example.com/old' } })
      # the same id after n8n's database was reset, for a later run
      reset = Fake.new(workflows: [workflow], executions: { 'w1' => Fake.execution('41', 'w1', 'success', NOW) }, custom_data: { '41' => { 'resultUrl' => 'https://example.com/new' } })

      links = [first, reset].map do |api|
        with_n8n({ 'jane@example.com' => api, 'owner@example.com' => Fake.new }, &:read).groups.first.cards.first.last_execution.dig(:result_link, :url)
      end

      assert_equal ['https://example.com/old', 'https://example.com/new'], links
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

    # the briefing under the greeting, after the prototype's ckBrief: at most two sentences
    test 'the briefing names the latest success of the last six days and the failure, or else what runs' do
      week_ago = briefing_card('old', :success, NOW - 7.days)
      yesterday = briefing_card('yesterday', :success, NOW - 1.day)
      latest = briefing_card('latest', :success, NOW - 2.hours)
      failed = briefing_card('failed', :error, NOW - 5.hours, active: false)
      running = briefing_card('running', :running, NOW - 10.minutes)

      assert_equal [[:success, 'latest'], [:failure, 'failed']], briefing(week_ago, yesterday, latest, failed, running)
      assert_equal [[:success, 'yesterday']], briefing(week_ago, yesterday, running)
      assert_equal [[:running, 'running']], briefing(week_ago, running, briefing_card('never'))
      assert_empty briefing(week_ago, briefing_card('never'))
    end

    test 'the briefing counts more than one failure rather than naming them' do
      failures = [briefing_card('a', :error, NOW - 1.hour), briefing_card('b', :error, NOW - 1.day)]

      assert_equal [[:failures, 2]], briefing(*failures)
      assert_equal [[:success, 'ok'], [:failures, 2]], briefing(briefing_card('ok', :success, NOW - 3.hours), *failures)
    end

    test 'on a Monday without failures the briefing sums up two runs or more of the weekend' do
      monday = Time.find_zone('Europe/Vienna').local(2026, 11, 16, 9)
      saturday = briefing_card('saturday', :success, monday - 2.days)
      sunday = briefing_card('sunday', :success, monday - 1.day)

      assert_equal [[:weekend, 2]], briefing(saturday, sunday, now: monday)
      assert_equal [[:success, 'sunday']], briefing(saturday, sunday, now: monday + 1.day)
      assert_equal [[:success, 'sunday']], briefing(sunday, now: monday)
      assert_equal [[:success, 'sunday'], [:failure, 'failed']], briefing(saturday, sunday, briefing_card('failed', :error, monday - 2.hours), now: monday)
    end

    test 'the workflows last read while n8n does not answer brief nothing' do
      assert_empty briefing(briefing_card('latest', :success, NOW - 2.hours), stale: true)
    end
  end
end
