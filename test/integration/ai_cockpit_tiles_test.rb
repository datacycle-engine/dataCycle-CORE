# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # The tiles of the start page, as their Turbo Frames load them (AiCockpitController#chats and
  # #workflows).
  class AiCockpitTilesTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    include DataCycleCore::AiCockpitTestHelper

    setup do
      @tester = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
    end

    def get_frame(path, frame)
      get_with_openwebui(path, headers: { 'Turbo-Frame' => frame })
    end

    # @param chats [Array<DataCycleCore::OpenWebuiChats::Chat>, Proc] what Open WebUI holds, or what it does
    def get_chats_frame(chats)
      DataCycleCore::OpenWebuiChats.stub(:recent, chats) { get_frame(ai_cockpit_chats_path, 'ai-cockpit-chats') }
    end

    # @param apis see AiCockpitTestHelper#with_n8n_logins
    def get_workflows_frame(apis = { N8N_OWNER_CREDENTIALS.first => DataCycleCore::N8nPublicApiFake.new }, usage: nil)
      with_n8n_logins(apis) do
        DataCycleCore::OpenRouterUsage.stub(:current, usage) { get(ai_cockpit_workflows_path, headers: { 'Turbo-Frame' => 'ai-cockpit-workflows' }) }
      end
    end

    def own_n8n_account
      DataCycleCore::N8nAccount.create!(user: @tester, n8n_user_id: 'n8n-user-id', email: 'jane@example.com', password: 'Stored1Secret')
    end

    # @return [Hash] the n8n of a member with a workflow of their own that runs on Mondays at 7:00 and
    #   failed yesterday, and the owner's with a shared one that runs daily at 8:00
    def member_and_shared_workflows(now)
      fake = DataCycleCore::N8nPublicApiFake
      {
        'jane@example.com' => fake.new(
          workflows: [fake.workflow('own1', name: 'Wochenbericht', project_id: 'project-jane@example.com')],
          executions: { 'own1' => fake.execution('41', 'own1', 'error', now - 1.day) }
        ),
        N8N_OWNER_CREDENTIALS.first => fake.new(
          workflows: [fake.workflow('shared1', name: 'Wetterbericht', project_id: "project-#{N8N_OWNER_CREDENTIALS.first}", nodes: [fake.schedule_trigger({ 'triggerAtHour' => 8 })])]
        )
      }
    end

    def patch_switch(id, apis, **params)
      with_n8n_logins(apis) { patch(ai_cockpit_workflow_active_path(id), params:, as: :json) }
    end

    test 'the tiles answer their frames with their empty states' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_chats_frame([])

      assert_response :success
      assert_no_match(/<html/, response.body)
      assert_select 'turbo-frame#ai-cockpit-chats' do
        assert_select 'section' do
          assert_select 'h2', text: 'Weiter, wo ihr aufgehört habt'
          assert_select '.ac-empty button[data-ai-cockpit-prompt=?]', 'Welche Veranstaltungen laufen am Wochenende?'
        end
        assert_select 'a.ac-link', false
      end

      get_workflows_frame

      assert_select 'turbo-frame#ai-cockpit-workflows' do
        assert_select '.ac-workflows-empty a[href=?]', new_n8n_session_path(return_to: '/n8n/workflow/new')
      end
    end

    test "the workflows tile shows a member's own workflows to switch and open, and the shared ones to look at" do
      grant_ai_cockpit(@tester)
      own_n8n_account
      sign_in(@tester)
      now = Time.zone.local(2026, 10, 28, 10)

      travel_to(now) { get_workflows_frame(member_and_shared_workflows(now)) }

      assert_response :success
      assert_select 'turbo-frame#ai-cockpit-workflows section' do
        assert_select '.ac-tile__header a.ac-link[href=?]', new_n8n_session_path, text: 'Alle in n8n'
        assert_equal(['Meine Workflows', 'Gemeinsame Workflows'], css_select('h3').map { |heading| heading.text.strip })

        assert_select '#ac-workflows-own + .ac-workflow-grid' do
          assert_select 'article.ac-workflow', 1 do
            assert_select '.ac-workflow__trigger', text: /Mo\., 7:00/
            assert_select 'button#ac-switch-own1[role=switch][aria-checked=true][aria-label=?][data-ai-cockpit-switch=?]', 'Zeitplan Wochenbericht aktiv', ai_cockpit_workflow_active_path('own1')
            assert_select '.ac-badge--error', text: 'Fehler'
            assert_select 'h4', text: 'Wochenbericht'
            assert_select '.ac-workflow__text', text: /Wochenbericht, described/
            assert_select 'a.ac-workflow__log[href=?]', new_n8n_session_path(return_to: '/n8n/workflow/own1/executions/41')
            assert_select 'a.ac-workflow__action[href=?]', new_n8n_session_path(return_to: '/n8n/workflow/own1'), text: 'Bearbeiten'
          end
          assert_select '.ac-workflow-new[href=?]', new_n8n_session_path(return_to: '/n8n/workflow/new')
        end

        assert_select '#ac-workflows-shared + .ac-workflow-grid' do
          assert_select 'article.ac-workflow', 1 do
            assert_select '.ac-workflow__trigger', text: /Täglich, 8:00/
            assert_select 'h4', text: 'Wetterbericht'
            assert_select '.ac-badge--idle', text: 'Bereit'
            assert_select '[role=switch], a', false
          end
          assert_select '.ac-workflow-new', false
        end
      end

      # "Auf einen Blick" comes along: the shared workflow runs next, the own one failed
      assert_select 'turbo-frame#ai-cockpit-workflows turbo-stream[action=replace][target=ac-glance] template' do |template|
        glance = Nokogiri::HTML5.fragment(template.first.inner_html)

        assert_equal 'Wetterbericht, Morgen 8:00', glance.at_css('.ac-glance__row-text').text.strip
        assert_equal '1 Workflow mit Fehler', glance.at_css('.ac-glance__error').text.strip
        assert_equal new_n8n_session_path(return_to: '/n8n/workflow/own1/executions/41'), glance.at_css('a.ac-glance__log')['href']
      end
    end

    test 'whoever works in n8n as its owner switches the shared workflows, whose failures link their log' do
      grant(@tester, 'n8n_workflows')
      sign_in(@tester)
      now = Time.zone.local(2026, 10, 28, 10)
      apis = member_and_shared_workflows(now)
      apis[N8N_OWNER_CREDENTIALS.first] = DataCycleCore::N8nPublicApiFake.new(
        workflows: [DataCycleCore::N8nPublicApiFake.workflow('shared1', name: 'Wetterbericht', project_id: "project-#{N8N_OWNER_CREDENTIALS.first}")],
        executions: { 'shared1' => DataCycleCore::N8nPublicApiFake.execution('7', 'shared1', 'error', now - 1.hour) }
      )

      DataCycleCore::Feature::AiCockpit.stub(:works_as_n8n_owner?, true) { travel_to(now) { get_workflows_frame(apis) } }

      assert_equal(['Gemeinsame Workflows'], css_select('h3').map { |heading| heading.text.strip })
      assert_select 'button#ac-switch-shared1[role=switch]'
      assert_select 'a.ac-workflow__log[href=?]', new_n8n_session_path(return_to: '/n8n/workflow/shared1/executions/7')
      assert_select 'turbo-stream template' do |template|
        assert_includes template.first.inner_html, 'ac-glance__log'
      end
    end

    test "a member sees a shared workflow's failure without a link to its log, and its run as running" do
      grant_ai_cockpit(@tester)
      sign_in(@tester)
      now = Time.zone.local(2026, 10, 28, 10)
      fake = DataCycleCore::N8nPublicApiFake
      apis = {
        N8N_OWNER_CREDENTIALS.first => fake.new(
          workflows: [fake.workflow('failed', name: 'Wetterbericht', project_id: "project-#{N8N_OWNER_CREDENTIALS.first}"), fake.workflow('busy', name: 'Pressetext', project_id: "project-#{N8N_OWNER_CREDENTIALS.first}")],
          executions: { 'failed' => fake.execution('7', 'failed', 'error', now - 1.hour) },
          running: [fake.execution('8', 'busy', 'running', now - 2.minutes)]
        )
      }

      travel_to(now) { get_workflows_frame(apis) }

      assert_equal(['Meine Workflows', 'Gemeinsame Workflows'], css_select('h3').map { |heading| heading.text.strip })
      assert_select 'article.ac-workflow--running' do
        assert_select '.ac-workflow__trigger', text: 'Gestartet 9:58'
        assert_select '.ac-badge--running', text: 'Läuft'
        assert_select 'a', false
      end
      assert_select 'turbo-stream template' do |template|
        glance = Nokogiri::HTML5.fragment(template.first.inner_html)

        assert_equal 'Wetterbericht', glance.css('.ac-glance__row-text').last.text.strip
        assert_nil glance.at_css('a')
      end
    end

    test 'while n8n does not answer, the workflows tile shows those last read without switches, or else its error' do
      grant_ai_cockpit(@tester)
      own_n8n_account
      sign_in(@tester)

      get_workflows_frame({})

      assert_response :service_unavailable
      assert_select 'turbo-frame#ai-cockpit-workflows [role=alert] button[data-ai-cockpit-tile-retry]'
      assert_select 'turbo-stream', false

      travel_to(Time.zone.local(2026, 10, 28, 19, 20)) { get_workflows_frame(member_and_shared_workflows(Time.current)) }
      get_workflows_frame({})

      assert_response :success
      assert_select '.ac-stale[role=alert]', text: /Stand von 19:20/
      assert_select '.ac-stale button[data-ai-cockpit-tile-retry]'
      assert_select 'article.ac-workflow--stale', 2
      assert_select '.ac-badge--unknown', text: 'Status unbekannt', count: 2
      assert_select '[role=switch], a.ac-workflow__action, a.ac-workflow__log', false
      assert_select 'turbo-stream template' do |template|
        assert_no_match(/ac-glance__row/, template.first.inner_html)
      end
    end

    test 'a switch answers the version a pause took offline, which "Rückgängig" sends back, and 404 for a workflow not the own' do
      grant_ai_cockpit(@tester)
      own_n8n_account
      sign_in(@tester)
      fake = DataCycleCore::N8nPublicApiFake
      own = fake.new(workflows: [fake.workflow('own1', project_id: 'project-jane@example.com'), fake.workflow('paused', project_id: 'project-jane@example.com', published: false)])
      apis = { 'jane@example.com' => own, N8N_OWNER_CREDENTIALS.first => fake.new(workflows: [fake.workflow('shared1', project_id: "project-#{N8N_OWNER_CREDENTIALS.first}")]) }

      patch_switch('own1', apis, active: false)

      assert_response :success
      assert_equal({ 'version_id' => 'version-own1' }, response.parsed_body)

      patch_switch('paused', apis, active: true, version_id: 'version-paused')

      assert_response :success
      assert_equal({ 'version_id' => nil }, response.parsed_body)

      patch_switch('shared1', apis, active: false)

      assert_response :not_found
      assert_equal([[:unpublish_workflow, 'own1'], [:publish_workflow, 'paused', 'version-paused']], own.calls)
      assert_empty apis[N8N_OWNER_CREDENTIALS.first].calls
    end

    test 'a switch without its state, while n8n does not answer, or without the permission is refused' do
      grant(@tester, 'openwebui_chat')
      own_n8n_account
      sign_in(@tester)

      patch_switch('own1', {}, active: false)

      assert_response :unauthorized

      grant(@tester, 'n8n_workflows')

      patch_switch('own1', {}, active: false)

      assert_response :bad_gateway

      patch_switch('own1', {})

      assert_response :bad_request
    end

    test 'the chats tile lists the latest chats into Open WebUI, with the start of their answers' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)
      now = Time.zone.local(2026, 10, 27, 14)
      chats = [
        DataCycleCore::OpenWebuiChats::Chat.new(id: 'c1', title: 'Herbst-Events für den Newsletter', snippet: 'Zwölf Veranstaltungen gefunden.', updated_at: now - 2.hours),
        DataCycleCore::OpenWebuiChats::Chat.new(id: 'c2', title: 'Pressetext Wintersaison', snippet: nil, updated_at: now - 3.days)
      ]

      travel_to(now) { get_chats_frame(chats) }

      assert_select 'turbo-frame#ai-cockpit-chats section' do
        assert_select '.ac-tile__header a.ac-link[href=?]', 'https://ai.example.com', text: 'Alle Chats'
        assert_select 'li a.ac-chat', 2
        assert_select 'li:first-child a.ac-chat[href=?]', 'https://ai.example.com/c/c1' do
          assert_select '.ac-chat__title', text: 'Herbst-Events für den Newsletter'
          assert_select '.ac-chat__snippet', text: 'Zwölf Veranstaltungen gefunden.'
          assert_select 'time.ac-chat__time[datetime=?]', chats.first.updated_at.iso8601, text: 'vor 2 Std.', count: 2
        end
        assert_select 'li:last-child .ac-chat__snippet', false
        assert_select 'a.ac-chats__all[href=?]', 'https://ai.example.com', text: 'Alle Chats in Open WebUI'
      end
    end

    # Turbo leaves a frame alone on an answer without a body, so the error comes with one
    test 'while Open WebUI does not answer, the chats tile shows its error with a retry' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_chats_frame(->(_user) { raise DataCycleCore::OpenWebuiService::Error, 'Open WebUI is unreachable: execution expired' })

      assert_response :service_unavailable
      assert_select 'turbo-frame#ai-cockpit-chats section' do
        assert_select '[role=alert] button[data-ai-cockpit-tile-retry]'
      end
    end

    test 'a tile renders nothing for whoever lacks its permission' do
      grant(@tester, 'n8n_workflows')
      sign_in(@tester)

      get_chats_frame(->(_user) { raise 'Open WebUI is asked for no one who may not chat' })

      assert_response :success
      assert_select 'turbo-frame#ai-cockpit-chats > *', false
    end

    # e.g. as the page Devise returns to after a frame met an expired session
    test 'a tile reached outside its frame leads to the page' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get ai_cockpit_workflows_path

      assert_redirected_to ai_cockpit_path
    end
  end
end
