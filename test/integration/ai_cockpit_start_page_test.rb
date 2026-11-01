# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # The start page (AiCockpitController), each part of it for whoever holds the permission it needs;
  # what its tiles load is AiCockpitTilesTest's.
  class AiCockpitStartPageTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    include DataCycleCore::AiCockpitTestHelper

    setup do
      @tester = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
    end

    def monthly_usage
      DataCycleCore::OpenRouterUsage::Usage.new(12.4, 20.0, 'monthly')
    end

    def with_start_page_config(**changes, &)
      DataCycleCore::Feature::AiCockpit.stub(:start_page, DataCycleCore::Feature::AiCockpit.start_page.merge(changes), &)
    end

    test 'a request without a dataCycle session goes to the sign in' do
      get ai_cockpit_path

      assert_redirected_to new_user_session_path
    end

    test 'the page loads its own entrypoint on a layout without the backend' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_with_openwebui(ai_cockpit_path)

      assert_response :success
      assert_equal 'no-store', response.headers['Cache-Control']
      assert_select 'html[lang=de]'
      assert_select 'script[type=module][src*=ai_cockpit]'
      assert_select '.off-canvas-content', false
      assert_select 'turbo-frame#ai-cockpit-chats[src=?][target=_top][loading=lazy]', ai_cockpit_chats_path
      # the workflows tile's answer brings "Auf einen Blick" along, so it loads with the page
      assert_select 'turbo-frame#ai-cockpit-workflows[src=?][target=_top]:not([loading])', ai_cockpit_workflows_path
      assert_select 'template#ac-tile-error [data-ai-cockpit-tile-retry]'
    end

    test 'the links in the tiles are plain links, which Turbo neither follows nor prefetches' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_with_openwebui(ai_cockpit_path)

      assert_select '.ac-tiles[data-turbo=false] > turbo-frame', 2
    end

    test 'the page speaks the UI locale of the user' do
      grant_ai_cockpit(@tester)
      @tester.update!(ui_locale: 'en')
      sign_in(@tester)

      get_with_openwebui(ai_cockpit_path)

      assert_select 'html[lang=en]'
      assert_select '.ac-composer__start', text: /Start chat/
      assert_select '.ac-suggestion[data-ai-cockpit-prompt=?]', 'Check the event data of the next two weeks for missing or contradictory details.', text: 'Check event data'
    end

    test 'a user who may use neither service is turned away' do
      sign_in(DataCycleCore::User.find_by(email: 'guest@datacycle.at'))

      get ai_cockpit_path

      assert_response :redirect
      assert_predicate flash[:alert], :present?
    end

    test 'the greeting follows the time of day and names the user' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      { 9 => 'Guten Morgen', 14 => 'Guten Tag', 20 => 'Guten Abend' }.each do |hour, greeting|
        travel_to(Time.zone.local(2026, 10, 27, hour)) { get_with_openwebui(ai_cockpit_path) }

        assert_select 'h1', text: "#{greeting}, #{@tester.given_name}."
      end
    end

    test 'the composer hands over to Open WebUI with the models and tool servers datacycle-docker ships' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_with_openwebui(ai_cockpit_path)

      assert_select 'form.ac-composer[action=?][method=get]', 'https://ai.example.com' do
        assert_select 'textarea[name=q]'
        assert_select 'select[name=model] option' do |options|
          assert_equal ['', 'datacycle-fast', 'datacycle-medium', 'datacycle-high', 'datacycle-eu', 'datacycle-auto', 'datacycle-free'], options.pluck('value')
          assert_equal ['Standard', 'dataCycle Fast'], options.first(2).map(&:text)
        end
        assert_select 'select:not([name]) option' do |options|
          assert_equal ['Standard', 'Fast'], options.first(2).map(&:text)
        end
        assert_select 'select[data-ai-cockpit-model] option[selected]', false
        assert_select 'button.ac-chip[aria-pressed=true]' do |chips|
          assert_equal ['server:mcp:datacycle', 'server:mcp:my_workflows', 'server:mcp:shared_workflows'], chips.pluck('data-ai-cockpit-tool')
        end
        assert_select '.ac-chip__dot--brand-datacycle'
        assert_select 'button[type=submit][disabled]'
      end
      assert_select '.ac-suggestions button[data-ai-cockpit-prompt]', 4
    end

    test 'a list a project leaves empty offers nothing' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      with_start_page_config(suggestions: nil, data_sources: nil) { get_with_openwebui(ai_cockpit_path) }

      assert_response :success
      assert_select '.ac-suggestions', false
      assert_select '.ac-composer__sources', false
    end

    test 'chat alone leaves the workflows out' do
      grant(@tester, 'openwebui_chat')
      sign_in(@tester)

      get_with_openwebui(ai_cockpit_path)

      assert_select 'form.ac-composer'
      assert_select 'turbo-frame#ai-cockpit-chats'
      assert_select 'turbo-frame#ai-cockpit-workflows', false
      assert_select '.ac-nav a[href=?]', 'https://ai.example.com'
      assert_select 'a[href^=?]', new_n8n_session_path, false
    end

    test 'workflows alone leave the composer and the chats out' do
      grant(@tester, 'n8n_workflows')
      sign_in(@tester)

      get_with_openwebui(ai_cockpit_path)

      assert_select 'form.ac-composer', false
      assert_select 'turbo-frame#ai-cockpit-chats', false
      assert_select 'turbo-frame#ai-cockpit-workflows'
      assert_select '.ac-nav a[href=?]', new_n8n_session_path
      assert_select '.ac-tab-bar a[href=?]', new_n8n_session_path
      assert_select 'a[href=?]', 'https://ai.example.com', false
    end

    test 'without an address of Open WebUI there is nothing to chat in' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_with_openwebui(ai_cockpit_path, url: nil)

      assert_select 'form.ac-composer', false
      assert_select 'turbo-frame#ai-cockpit-chats', false
    end

    test 'the avatar menu signs out with a DELETE' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_with_openwebui(ai_cockpit_path)

      assert_select '#ac-account-menu[role=menu][hidden]' do
        assert_select 'a[role=menuitem][href=?]', 'https://ai.example.com'
        assert_select 'form[action=?] input[name=_method][value=delete]', destroy_user_session_path
        assert_select 'form button[role=menuitem]', text: 'Abmelden'
      end
      assert_select 'button[aria-controls=ac-account-menu][aria-label=?]', "#{@tester.initials}, Profil und Abmelden"
    end

    test 'the usage and the footer lead to the portal, and only the links a project configures show' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_with_openwebui(ai_cockpit_path, usage: monthly_usage)

      portal = 'https://portal.ai-platform.datacycle.app'

      assert_select '.ac-nav a[href=?]', portal, text: /Verbrauch/
      assert_select '.ac-glance a[href=?]', portal
      assert_select '.ac-footer a' do |anchors|
        assert_equal [portal], anchors.pluck('href')
        assert_equal ['Zum feratelAIplus-Portal'], anchors.map(&:text)
      end

      with_start_page_config(links: {}) { get_with_openwebui(ai_cockpit_path, usage: monthly_usage) }

      assert_select '.ac-nav a', text: /Verbrauch/, count: 0
      assert_select '.ac-glance a', false
      assert_select '.ac-footer a', false

      links = { portal: 'https://portal.example.com', help: 'https://help.example.com', privacy: '', marketplace: 'https://market.example.com', templates: '', imprint: 'https://imprint.example.com' }
      with_start_page_config(links:) { get_with_openwebui(ai_cockpit_path, usage: monthly_usage) }

      assert_select '.ac-nav a[href=?]', 'https://portal.example.com'
      assert_select '.ac-glance a[href=?]', 'https://portal.example.com'
      assert_select '.ac-footer a' do |anchors|
        assert_equal ['https://imprint.example.com', 'https://help.example.com', 'https://market.example.com', 'https://portal.example.com'], anchors.pluck('href')
        assert_equal ['Impressum', 'Hilfe', 'Mehr Agenten und Workflows im feratelAIplus-Marktplatz', 'Zum feratelAIplus-Portal'], anchors.map(&:text)
      end
    end

    test 'the header names the user and the instance beside the avatar' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_with_openwebui(ai_cockpit_path)

      assert_select '.ac-header__user' do
        assert_select '.ac-header__name', text: @tester.full_name_or_email
        assert_select 'span', text: I18n.t('title', locale: :de)
      end
    end

    test 'every logo the page draws by reference is on the page' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_with_openwebui(ai_cockpit_path)

      references = css_select('use').pluck('href')

      assert_equal ['#ac-logo', '#ac-logo-datacycle', '#ac-logo-pixelpoint'], references.uniq.sort
      references.uniq.each { |reference| assert_select "svg.ac-symbols symbol#{reference}" }
      assert_select 'svg.ac-symbols linearGradient#ac-logo-gradient'
    end

    test 'every svg holds its size until the stylesheet at the end of the page arrives' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_with_openwebui(ai_cockpit_path, usage: monthly_usage)

      assert_select 'svg.ac-gauge__arc'
      assert_empty css_select('svg').reject { |svg| svg['width'] && svg['height'] }.map(&:to_html)
    end

    test 'the theme switch keeps its choice under the key the layout applies before the page paints' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_with_openwebui(ai_cockpit_path)

      key = DataCycleCore::AiCockpitHelper::THEME_STORAGE_KEY

      assert_select 'head script', text: /localStorage\.getItem\("#{key}"\)/
      # the attribute theme_switch.js reads back and _tokens.scss styles
      assert_select 'head script', text: /document\.documentElement\.dataset\.acTheme = theme/
      assert_select '.ac-theme-switch[role=group][data-ai-cockpit-theme-switch=?]', key do
        assert_select 'button[data-theme-choice]' do |options|
          assert_equal ['system', 'light', 'dark'], options.pluck('data-theme-choice')
          assert_equal ['true', 'false', 'false'], options.pluck('aria-pressed')
          assert_equal ['Darstellung: Auto', 'Darstellung: Hell', 'Darstellung: Dunkel'], options.pluck('aria-label')
        end
      end
    end

    test '"Auf einen Blick" shows what the OpenRouter key spent of its monthly limit' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      travel_to(Time.zone.local(2026, 10, 27, 12)) { get_with_openwebui(ai_cockpit_path, usage: monthly_usage) }

      assert_select '.ac-glance__headline', text: 'Token im Oktober'
      assert_select '.ac-glance__meta', text: 'vom Monatsbudget'
      assert_no_match(/\$/, css_select('.ac-glance').text)
      assert_select '.ac-gauge[role=img][aria-label=?]', '62 Prozent des Monatsbudgets verbraucht'
      assert_select '.ac-gauge__value', text: '62 %'
      # the arc of the prototype's gauge (lib/gauge.ts) at 62 %
      assert_select 'path.ac-gauge__fill[d=?]', 'M34.2 134 A76 76 0 0 1 136.6 29.4'
    end

    # the workflows tile's frame replaces the placeholder once it knows the next run or a failure
    test '"Auf einen Blick" stays out without a limit on the OpenRouter key, until the workflows have loaded' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_with_openwebui(ai_cockpit_path, usage: nil)

      assert_response :success
      assert_select '.ac-glance', false
      assert_select '.ac-intro > #ac-glance[hidden]:empty'
    end

    test 'the sidebar links the start page for whoever may use either service, instead of Open WebUI and n8n' do
      grant(@tester, 'n8n_workflows')
      sign_in(@tester)

      get root_path

      assert_select 'a.ai-cockpit-link[href=?][target=_blank]', ai_cockpit_path
      assert_select 'a.n8n-link', false
      assert_select 'a.openwebui-link', false

      sign_in(DataCycleCore::User.find_by(email: 'guest@datacycle.at'))
      get root_path

      assert_select 'a.ai-cockpit-link', false
    end
  end
end
