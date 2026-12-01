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
          # the mark of a first visit, together with the workflows tile's (_welcome.scss)
          assert_select '.ac-empty.ac-chats-empty button[data-ai-cockpit-prompt=?]', 'Welche Veranstaltungen laufen am Wochenende?'
        end
        assert_select 'a.ac-link, a.ac-tile__link', false
      end

      get_workflows_frame

      assert_select 'turbo-frame#ai-cockpit-workflows' do
        assert_select '.ac-workflows-empty a[href=?]', new_n8n_session_path(return_to: '/n8n/workflow/new')
        # nothing to add beside the heading, or to lay out as tiles or a list
        assert_select '.ac-workflows-actions', false
        # a first visit's line, which takes the card's place below 640 px
        assert_select '.ac-workflows-empty + .ac-workflows-empty-compact' do
          assert_select '.ac-workflows-empty-compact__title', text: 'Noch keine Workflows'
          assert_select 'a[href=?]', new_n8n_session_path(return_to: '/n8n/workflow/new'), text: 'In n8n anlegen'
        end
      end

      start_page = DataCycleCore::Feature::AiCockpit.start_page
      DataCycleCore::Feature::AiCockpit.stub(:start_page, start_page.merge(links: start_page[:links].merge(templates: 'https://templates.example.com'))) { get_workflows_frame }

      assert_select '.ac-workflows-empty-compact a[href=?]', 'https://templates.example.com', text: 'Mit einer Vorlage starten'
    end

    test "the workflows tile shows a member's own workflows to switch and open, and the shared ones to look at" do
      grant_ai_cockpit(@tester)
      own_n8n_account
      sign_in(@tester)
      now = Time.zone.local(2026, 10, 28, 10)

      travel_to(now) { get_workflows_frame(member_and_shared_workflows(now)) }

      assert_response :success
      assert_select 'turbo-frame#ai-cockpit-workflows section' do
        # n8n, a new workflow without the templates a project leaves unlinked, and tiles or a list
        assert_select '.ac-tile__header .ac-workflows-actions' do
          assert_select 'a.ac-workflows-actions__n8n[href=?]', new_n8n_session_path, text: 'n8n öffnen'
          assert_select 'a.ac-workflow-new--header[href=?]', new_n8n_session_path(return_to: '/n8n/workflow/new'), text: 'Neuer Workflow'
          assert_select '.ac-view-switch[role=group][aria-label=?][data-ai-cockpit-workflows-view=?] button[data-view]', 'Darstellung der Workflows', DataCycleCore::AiCockpitHelper::WORKFLOWS_VIEW_STORAGE_KEY do |buttons|
            assert_equal ['tiles', 'list'], buttons.pluck('data-view')
            assert_equal ['Als Kacheln', 'Als Liste'], buttons.pluck('aria-label')
          end
        end
        assert_equal(['Meine Workflows', 'Gemeinsame Workflows'], css_select('h3').map { |heading| heading.text.strip })

        assert_select '#ac-workflows-own ~ .ac-workflow-grid' do
          assert_select 'article.ac-workflow#ac-workflow-own1.ac-workflow--error', 1 do
            assert_select 'h4', text: 'Wochenbericht'
            assert_select '.ac-workflow__text', text: /Wochenbericht, described/
            # the last run links its log in n8n, the schedule says when it runs
            assert_select '.ac-workflow__state a.ac-workflow__status.ac-workflow__status--error[href=?][title=?]', new_n8n_session_path(return_to: '/n8n/workflow/own1/executions/41'), 'Protokoll öffnen', text: 'Fehler · gestern 10:00'
            assert_select '.ac-workflow__plan', text: 'Zeitplan: Mo., 7:00'
            assert_select '.ac-workflow__actions' do
              assert_select 'button#ac-switch-own1.ac-switch[role=switch][aria-checked=true][aria-label=?][data-ai-cockpit-switch=?]', 'Zeitplan Wochenbericht aktiv', ai_cockpit_workflow_active_path('own1')
              assert_select 'a.ac-workflow__action[href=?][title=?]', new_n8n_session_path(return_to: '/n8n/workflow/own1'), 'In n8n bearbeiten', text: 'Bearbeiten'
            end
          end
          # without templates the tile adds a blank workflow straight away
          assert_select 'a.ac-workflow-new--tile[href=?]', new_n8n_session_path(return_to: '/n8n/workflow/new'), text: 'Neuer Workflow'
        end

        assert_select '#ac-workflows-shared ~ .ac-workflow-grid' do
          assert_select 'article.ac-workflow.ac-workflow--idle', 1 do
            assert_select 'h4', text: 'Wetterbericht'
            assert_select 'span.ac-workflow__status', text: 'Noch nicht gelaufen'
            assert_select '.ac-workflow__plan', text: 'Zeitplan: Täglich, 8:00'
            assert_select '[role=switch], a', false
          end
          assert_select '.ac-workflow-new', false
        end
        # the list's head, which the tiles hide
        assert_select '.ac-workflow-list-head[aria-hidden=true]', 2
      end

      # the briefing under the greeting comes along: the own workflow failed yesterday
      assert_select 'turbo-frame#ai-cockpit-workflows turbo-stream[action=replace][target=ac-greeting-lead] template' do |template|
        lead = Nokogiri::HTML5.fragment(template.first.inner_html).at_css('p#ac-greeting-lead.ac-briefing')

        assert_equal 'Wochenbericht ist gestern um 10:00 fehlgeschlagen.', lead.text.squish
        assert_equal '#ac-workflow-own1', lead.at_css('a.ac-briefing__name--error')['href']
      end

      # "Auf einen Blick" comes along with the shared workflow, which runs next
      assert_select 'turbo-frame#ai-cockpit-workflows turbo-stream[action=replace][target=ac-glance] template' do |template|
        glance = Nokogiri::HTML5.fragment(template.first.inner_html)

        assert_equal 'Wetterbericht, Morgen 8:00', glance.at_css('.ac-glance__next-text').text.strip
        # the one the page brought rose with it, this one replaces it in place (_rise.scss)
        assert_not glance.at_css('aside#ac-glance').key?('data-ac-rise')
      end
    end

    test 'where the start page links templates, a new workflow opens a menu: blank or from a template' do
      grant_ai_cockpit(@tester)
      own_n8n_account
      sign_in(@tester)
      now = Time.zone.local(2026, 10, 28, 10)
      start_page = DataCycleCore::Feature::AiCockpit.start_page

      DataCycleCore::Feature::AiCockpit.stub(:start_page, start_page.merge(links: start_page[:links].merge(templates: 'https://templates.example.com'))) do
        travel_to(now) { get_workflows_frame(member_and_shared_workflows(now)) }
      end

      # the tile's menu opens where the tile was clicked
      { header: false, tile: true }.each do |placement, at_pointer|
        assert_select "button.ac-workflow-new--#{placement}[aria-haspopup=menu][aria-controls=ac-new-workflow-#{placement}]"
        assert_select "#ac-new-workflow-#{placement}.ac-popover[role=menu][hidden]" do |menus|
          assert_equal at_pointer, menus.first.key?('data-at-pointer')
          assert_select 'a[role=menuitem]' do |items|
            assert_equal [new_n8n_session_path(return_to: '/n8n/workflow/new'), 'https://templates.example.com'], items.pluck('href')
            assert_equal(['Leer anlegen', 'Aus Vorlage'], items.map { |item| item.text.strip })
          end
        end
      end
    end

    test 'a card whose last run succeeded links the result its workflow set in n8n, own or shared, in the tile as in JSON' do
      grant_ai_cockpit(@tester)
      own_n8n_account
      sign_in(@tester)
      fake = DataCycleCore::N8nPublicApiFake
      owner = N8N_OWNER_CREDENTIALS.first
      apis = {
        'jane@example.com' => fake.new(
          workflows: [fake.workflow('own1', name: 'Event-Newsletter erstellen', project_id: 'project-jane@example.com'), fake.workflow('own2', project_id: 'project-jane@example.com')],
          executions: { 'own1' => fake.execution('41', 'own1', 'success', 1.hour.ago), 'own2' => fake.execution('42', 'own2', 'success', 2.hours.ago) },
          custom_data: { '41' => { 'resultUrl' => 'https://datacycle.example.com/things/1', 'resultLabel' => 'Entwurf öffnen' }, '42' => { 'resultUrl' => 'javascript:alert(1)' } }
        ),
        owner => fake.new(
          workflows: [fake.workflow('shared1', name: 'Wetterbericht', project_id: "project-#{owner}")],
          executions: { 'shared1' => fake.execution('43', 'shared1', 'success', 3.hours.ago) },
          custom_data: { '43' => { 'resultUrl' => 'https://example.com/weather' } }
        )
      }

      get_workflows_frame(apis)

      assert_select '#ac-workflow-own1 .ac-workflow__text', text: /\AEvent-Newsletter erstellen, described\s+Entwurf öffnen\z/ do
        assert_select 'a.ac-workflow__result[href=?][aria-describedby=?]', 'https://datacycle.example.com/things/1', 'ac-workflow-own1-title', text: 'Entwurf öffnen'
      end
      assert_select '#ac-workflow-own2 .ac-workflow__result', false
      assert_select '#ac-workflow-shared1 a.ac-workflow__result[href=?]', 'https://example.com/weather', text: 'Ergebnis öffnen'

      with_n8n_logins(apis) { DataCycleCore::OpenRouterUsage.stub(:current, nil) { get(ai_cockpit_workflows_path, headers: { 'Accept' => 'application/json' }) } }

      executions = response.parsed_body['groups'].flat_map { |group| group['cards'] }.to_h { |card| [card['id'], card['last_execution']] }

      assert_equal ['https://datacycle.example.com/things/1', 'Entwurf öffnen'], executions['own1'].values_at('result_url', 'result_label')
      # the label defaults as on the card
      assert_equal ['https://example.com/weather', 'Ergebnis öffnen'], executions['shared1'].values_at('result_url', 'result_label')
      assert_not executions['own2'].key?('result_url')
      assert_not executions['own1'].key?('result_link')
    end

    test 'a card last read while n8n does not answer shows no result link, which may be outdated' do
      grant_ai_cockpit(@tester)
      own_n8n_account
      sign_in(@tester)
      fake = DataCycleCore::N8nPublicApiFake
      apis = {
        'jane@example.com' => fake.new(
          workflows: [fake.workflow('own1', project_id: 'project-jane@example.com')],
          executions: { 'own1' => fake.execution('41', 'own1', 'success', 1.hour.ago) },
          custom_data: { '41' => { 'resultUrl' => 'https://example.com/drafts/41' } }
        ),
        N8N_OWNER_CREDENTIALS.first => fake.new
      }

      get_workflows_frame(apis)

      assert_select 'a.ac-workflow__result[href=?]', 'https://example.com/drafts/41'

      get_workflows_frame({})

      assert_select 'article.ac-workflow--stale'
      assert_select 'a.ac-workflow__result', false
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
      assert_select 'a.ac-workflow__status[href=?]', new_n8n_session_path(return_to: '/n8n/workflow/shared1/executions/7')
      # n8n's owner adds workflows to the shared ones
      assert_select '.ac-workflows-actions .ac-workflow-new--header'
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
        assert_select 'span.ac-workflow__status.ac-workflow__status--running', text: 'Läuft seit 9:58'
        assert_select '.ac-workflow__text', text: 'Ihr müsst nicht warten. Wir melden uns, sobald er fertig ist.'
        assert_select 'a', false
      end
      assert_select 'article.ac-workflow--error span.ac-workflow__status', text: 'Fehler · heute 9:00'
      assert_select 'turbo-stream[target=ac-glance] template' do |template|
        assert_empty Nokogiri::HTML5.fragment(template.first.inner_html).css('a[href*="/executions/"]')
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
      # n8n still opens beside the heading, with nothing to add or lay out as tiles or a list
      assert_select 'turbo-frame#ai-cockpit-workflows .ac-tile__header' do
        assert_select 'a.ac-workflows-actions__n8n[href=?]', new_n8n_session_path, text: 'n8n öffnen'
        assert_select '.ac-workflow-new, .ac-view-switch', false
      end

      last_read = Time.zone.local(2026, 10, 28, 19, 20)
      travel_to(last_read) { get_workflows_frame(member_and_shared_workflows(Time.current)) }
      # within the 7 days AiCockpitWorkflows keeps the last read
      travel_to(last_read + 1.hour) { get_workflows_frame({}) }

      assert_response :success
      assert_select '.ac-stale[role=alert]', text: /Stand von 19:20/
      assert_select '.ac-stale button[data-ai-cockpit-tile-retry]'
      assert_select 'article.ac-workflow--stale', 2
      assert_select 'span.ac-workflow__status--unknown', text: 'Status unbekannt', count: 2
      assert_select '.ac-workflow__plan, [role=switch], a.ac-workflow__action, a.ac-workflow__status', false
      assert_select 'turbo-stream template' do |template|
        assert_no_match(/ac-glance__next/, template.first.inner_html)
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

      assert_response :forbidden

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
        assert_select '.ac-tile__section--card .ac-tile__header a.ac-tile__link[href=?]', 'https://ai.example.com', text: 'Alle Chats'
        assert_select 'li a.ac-chat', 2
        assert_select 'li:first-child a.ac-chat[href=?]', 'https://ai.example.com/c/c1' do
          # the aiCockpit's mark beside the start of the answer, a speech bubble
          assert_select '.ac-chat__mark svg use[href="#ac-logo"]'
          assert_select '.ac-chat__title', text: 'Herbst-Events für den Newsletter'
          assert_select '.ac-chat__snippet', text: 'Zwölf Veranstaltungen gefunden.'
          assert_select 'time.ac-chat__time[datetime=?]', chats.first.updated_at.iso8601, text: 'vor 2 Std.', count: 1
          assert_select '.ac-chat__cta[aria-hidden=true]', text: 'Weiterschreiben'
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

    # A tile has templates for HTML and JSON only: text/plain would raise ActionView::MissingTemplate.
    test 'a tile asked for neither HTML nor JSON leads to the page' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get ai_cockpit_chats_path, headers: { 'Accept' => 'text/plain' }

      assert_redirected_to ai_cockpit_path
    end
  end
end
