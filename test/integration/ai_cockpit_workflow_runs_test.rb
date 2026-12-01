# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # The run buttons of the workflows tile and what they ask (AiCockpitController#run_workflow and
  # #workflow_execution).
  class AiCockpitWorkflowRunsIntegrationTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    include DataCycleCore::AiCockpitTestHelper

    Fake = DataCycleCore::N8nPublicApiFake
    OWNER = N8N_OWNER_CREDENTIALS.first

    setup do
      @tester = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
      DataCycleCore::N8nAccount.create!(user: @tester, n8n_user_id: 'n8n-user-id', email: 'jane@example.com', password: 'Stored1Secret')
      Rails.cache.clear
    end

    def runnable(id, project_id, **)
      Fake.workflow(id, project_id:, nodes: [Fake.schedule_trigger(disabled: true), Fake.called_trigger], **)
    end

    # a member's own workflow and a shared one that both run, and one of each that does not
    def apis(running: [])
      {
        'jane@example.com' => Fake.new(workflows: [runnable('own1', 'project-jane@example.com', name: 'Wochenbericht'), Fake.workflow('scheduled', project_id: 'project-jane@example.com')]),
        OWNER => Fake.new(workflows: [runnable('shared1', "project-#{OWNER}", name: 'Wetterbericht')], running:)
      }
    end

    def get_workflows_frame(apis)
      with_n8n_logins(apis) do
        DataCycleCore::OpenRouterUsage.stub(:current, nil) { get(ai_cockpit_workflows_path, headers: { 'Turbo-Frame' => 'ai-cockpit-workflows' }) }
      end
    end

    def post_run(id, apis, start: ->(*) { '42' })
      DataCycleCore::N8nStarter.stub(:start, start) do
        with_n8n_logins(apis) { post(ai_cockpit_workflow_run_path(id), as: :json) }
      end
    end

    test 'a runnable card has a run button that carries the texts of its toasts, an own one beside "Bearbeiten"' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_workflows_frame(apis)

      assert_select 'article.ac-workflow', 3
      assert_select 'button.ac-run', 2
      assert_select 'button#ac-run-own1.ac-run[data-ai-cockpit-run=?][data-toast-started=?][data-toast-success=?]', ai_cockpit_workflow_run_path('own1'), 'Wochenbericht gestartet', 'Wochenbericht abgeschlossen' do
        assert_select '[data-ai-cockpit-run-label]', text: 'Ausführen'
      end
      # run, the switch of its schedule and edit, in that order, as buttons with an icon each
      assert_select 'button#ac-run-own1 ~ a.ac-workflow__action', text: 'Bearbeiten'
      assert_select 'button#ac-run-shared1:not([aria-disabled])'
      assert_select 'button#ac-run-shared1 + a', false
      assert_select 'button#ac-run-scheduled', false
    end

    test "a card that runs keeps its run button, disabled, and a member sees no link into the owner's n8n" do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_workflows_frame(apis(running: [Fake.execution('8', 'shared1', 'running', 2.minutes.ago)]))

      assert_select 'article.ac-workflow--running' do
        assert_select 'button#ac-run-shared1.ac-run--running[aria-disabled=true][aria-busy=true][title=?]', 'Läuft …', text: 'Läuft …'
        assert_select 'a', false
      end
    end

    test 'while n8n does not answer, the cards last read have no run button' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_workflows_frame(apis)
      get_workflows_frame({})

      assert_select '.ac-stale'
      assert_select 'button.ac-run', false
    end

    test 'a run answers 202 with where to follow it, and a link into n8n only for an own workflow' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      post_run('own1', apis)

      assert_response :accepted
      assert_equal({ 'status' => 'running', 'poll_url' => ai_cockpit_workflow_execution_url('own1', '42'), 'log_url' => new_n8n_session_url(return_to: '/n8n/workflow/own1/executions/42') }, response.parsed_body)

      post_run('shared1', apis)

      assert_response :accepted
      assert_nil response.parsed_body['log_url']
    end

    test 'a run is refused for a workflow that does not run, that runs already, while n8n refuses it, and without the permission' do
      grant(@tester, 'openwebui_chat')
      sign_in(@tester)

      post_run('own1', apis)

      assert_response :forbidden

      grant(@tester, 'n8n_workflows')

      post_run('scheduled', apis)

      assert_response :not_found

      post_run('shared1', apis(running: [Fake.execution('8', 'shared1', 'running', 1.minute.ago)]))

      assert_response :conflict

      post_run('own1', apis, start: ->(*) { raise DataCycleCore::N8nService::Error, 'n8n answered the starter with 500: Error in workflow' })

      assert_response :bad_gateway
    end

    test "a run's status answers as the start did, and 404 for an execution not of the workflow" do
      grant_ai_cockpit(@tester)
      sign_in(@tester)
      own = apis
      own['jane@example.com'] = Fake.new(
        workflows: [runnable('own1', 'project-jane@example.com'), runnable('own2', 'project-jane@example.com')],
        executions: { 'own1' => Fake.execution('42', 'own1', 'success', 1.minute.ago), 'own2' => Fake.execution('43', 'own2', 'success', 1.minute.ago) },
        custom_data: { '42' => { 'resultUrl' => 'https://example.com/drafts/42' }, '43' => { 'resultUrl' => 'https://example.com/posts/43', 'resultLabel' => 'Post öffnen' } }
      )

      with_n8n_logins(own) { get(ai_cockpit_workflow_execution_path('own1', '42'), headers: { 'Accept' => 'application/json' }) }

      assert_response :success
      assert_equal 'success', response.parsed_body['status']
      assert_equal new_n8n_session_url(return_to: '/n8n/workflow/own1/executions/42'), response.parsed_body['log_url']
      # the result the run set, which the toast links rather than the log, with the label it set or else ours
      assert_equal ['https://example.com/drafts/42', 'Ergebnis öffnen'], response.parsed_body.values_at('result_url', 'result_label')

      with_n8n_logins(own) { get(ai_cockpit_workflow_execution_path('own2', '43'), headers: { 'Accept' => 'application/json' }) }

      assert_equal ['https://example.com/posts/43', 'Post öffnen'], response.parsed_body.values_at('result_url', 'result_label')

      # a result link n8n fails to hand out leaves the run's success to say, without the link
      own['jane@example.com'] = Fake.new(
        workflows: [runnable('own3', 'project-jane@example.com')],
        executions: { 'own3' => Fake.execution('44', 'own3', 'success', 1.minute.ago) },
        custom_data: { '44' => -> { raise DataCycleCore::N8nService::Error, 'n8n is unreachable: execution expired' } }
      )
      with_n8n_logins(own) { get(ai_cockpit_workflow_execution_path('own3', '44'), headers: { 'Accept' => 'application/json' }) }

      assert_response :success
      assert_equal ['success', false], [response.parsed_body['status'], response.parsed_body.key?('result_url')]

      with_n8n_logins(own) { get(ai_cockpit_workflow_execution_path('shared1', '42'), headers: { 'Accept' => 'application/json' }) }

      assert_response :not_found
    end
  end
end
