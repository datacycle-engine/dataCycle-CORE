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
      # both tiles load with the page: the workflows tile's answer brings "Auf einen Blick" along, and a
      # first visit's welcome needs the answers of both
      assert_select 'turbo-frame#ai-cockpit-chats[src=?][target=_top]:not([loading])', ai_cockpit_chats_path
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
      assert_select '#ac-suggestions-menu [role=menuitem][data-ai-cockpit-prompt=?] b', 'Check the event data of the next two weeks for missing or contradictory details.', text: 'Check event data'
      assert_select '#ac-model-menu [role=menuitemradio] b', text: 'Medium haul'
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

        assert_select 'h1 .ac-greeting__daytime', text: "#{greeting}, #{@tester.given_name}."
      end
      # the workflows tile replaces the lead with its briefing (ai_cockpit/_briefing.html.erb)
      assert_select 'h1 + p#ac-greeting-lead', text: 'Womit fangen wir heute an?'
    end

    # _welcome.scss shows the welcome instead while neither tile has anything (AiCockpitTilesTest)
    test 'the page holds the welcome of a first visit, with questions to try below the composer' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_with_openwebui(ai_cockpit_path)

      assert_select 'h1 .ac-greeting__welcome', text: "Willkommen, #{@tester.given_name}."
      assert_select 'p#ac-greeting-lead + p.ac-greeting__lead--welcome', text: 'Das aiCockpit kennt eure Daten aus dataCycle. Probiert es aus.'
      assert_select '.ac-intro .ac-composer-hint + section.ac-example-prompts[aria-labelledby=ac-example-prompts-title]' do
        assert_select 'h2#ac-example-prompts-title', text: 'Zum Ausprobieren'
        assert_select 'button.ac-example-prompts__item[type=button]' do |buttons|
          assert_equal ['Welche Veranstaltungen laufen am Wochenende?', 'Schlag mir drei leichte Wanderungen vor.', 'Schreib einen Newsletter-Teaser für den Herbst.'], buttons.pluck('data-ai-cockpit-prompt')
          assert_equal(buttons.pluck('data-ai-cockpit-prompt'), buttons.map { |button| button.text.strip })
        end
        assert_select '.ac-example-prompts__icon svg', 3
      end

      with_start_page_config(example_prompts: nil) { get_with_openwebui(ai_cockpit_path) }

      assert_select '.ac-example-prompts', false
    end

    test 'the composer hands over to Open WebUI with the models and tool servers datacycle-docker ships' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_with_openwebui(ai_cockpit_path)

      assert_select 'form.ac-composer[action=?][method=get]', 'https://ai.example.com' do
        assert_select 'textarea[name=q]'
        # the model the configuration marks as default, which the menu changes (javascripts/ai_cockpit/composer.js)
        assert_select 'input[type=hidden][name=model][value=datacycle-medium][data-ai-cockpit-model]'
        assert_select 'button[aria-haspopup=menu][aria-controls=ac-model-menu][aria-label=?]', 'Modell: Mittelstrecke' do
          assert_select '.ac-route[data-route=medium]'
          assert_select '[data-ai-cockpit-model-label]', text: 'Mittelstrecke'
        end
        assert_select '#ac-model-menu[hidden]' do
          assert_select '.ac-popover__heading', text: /Modell wählen\s*Wie weit soll eure Frage fliegen\?/
          assert_select '[role=menu][aria-label=?] button[role=menuitemradio]', 'Modell wählen' do |items|
            assert_equal ['datacycle-fast', 'datacycle-medium', 'datacycle-high', 'datacycle-eu'], items.pluck('data-ai-cockpit-model-choice')
            assert_equal ['false', 'true', 'false', 'false'], items.pluck('aria-checked')
            assert_equal(['short', 'medium', 'long', 'europe'], items.map { |item| item.at_css('.ac-route')['data-route'] })
            assert_equal(['Kurzstrecke', 'Mittelstrecke', 'Langstrecke', 'Europa'], items.map { |item| item.at_css('b').text })
            assert_equal(['schnelle Fragen', 'Alltag', 'Analysen', 'Verarbeitung in der EU'], items.map { |item| item.at_css('small').text })
          end
        end
        assert_select 'select', false
        # the suggestions fill the field from a menu in the composer, no longer from chips below it
        assert_select 'button[aria-haspopup=menu][aria-controls=ac-suggestions-menu][aria-label=?]', 'Vorschläge'
        assert_select '#ac-suggestions-menu[hidden]' do
          assert_select '.ac-popover__heading', text: 'Womit fangen wir an?'
          assert_select '[role=menu] button[role=menuitem][data-ai-cockpit-prompt]' do |items|
            assert_equal 4, items.size
            assert_equal 'Newsletter-Text entwerfen', items.first.at_css('b').text
            assert_equal 'Entwirf einen kurzen Newsletter-Text zu den Highlights der kommenden Woche.', items.first.at_css('small').text
          end
        end
        assert_select '.ac-composer__sources-label', text: 'Meine Datenquellen'
        assert_select 'button.ac-source[aria-pressed=true]' do |chips|
          assert_equal ['server:mcp:datacycle', 'server:mcp:my_workflows', 'server:mcp:shared_workflows'], chips.pluck('data-ai-cockpit-tool')
          assert_equal(['ac-source--brand-datacycle', 'ac-source--brand-n8n', 'ac-source--brand-n8n'], chips.map { |chip| chip['class'].split.grep(/--/).first })
        end
        assert_select 'button[type=submit][disabled]'
      end
      assert_select '.ac-suggestions', false
      assert_select '.ac-composer-hint', text: 'Der Chat öffnet sich in Open WebUI, eure Frage kommt mit.'
    end

    test 'a list a project leaves empty offers nothing' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      with_start_page_config(models: nil, suggestions: nil, data_sources: nil) { get_with_openwebui(ai_cockpit_path) }

      assert_response :success
      assert_select 'form.ac-composer textarea[name=q]'
      assert_select '[aria-controls=ac-model-menu]', false
      assert_select 'input[name=model]', false
      assert_select '[aria-controls=ac-suggestions-menu]', false
      assert_select '.ac-composer__sources', false
    end

    test 'without a default the first model is chosen, and a model without a route draws none' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      models = [{ id: 'datacycle-auto', label: 'Auto' }, { id: 'datacycle-free', label: 'Free', description: 'kostenlos' }]
      with_start_page_config(models:) { get_with_openwebui(ai_cockpit_path) }

      assert_select 'input[name=model][value=datacycle-auto]'
      assert_select 'button[aria-controls=ac-model-menu][aria-label=?]', 'Modell: Auto'
      assert_select '#ac-model-menu button[role=menuitemradio]' do |items|
        assert_equal ['true', 'false'], items.pluck('aria-checked')
        assert_equal([nil, 'kostenlos'], items.map { |item| item.at_css('small')&.text })
      end
      assert_select '#ac-model-menu .ac-route[data-route]', false
    end

    test 'more models than the menu holds come in native selects, with the full labels from 640 px and the names on a phone' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      models = [
        { id: 'datacycle-fast', label: 'Kurzstrecke', description: 'schnelle Fragen' },
        { id: 'datacycle-medium', label: 'Mittelstrecke', description: 'Alltag', default: true },
        { id: 'datacycle-high', label: 'Langstrecke', description: 'Analysen' },
        { id: 'datacycle-eu', label: 'Europa' },
        { id: 'datacycle-free', label: 'Free' }
      ]
      with_start_page_config(models:) { get_with_openwebui(ai_cockpit_path) }

      assert_select 'input[type=hidden][name=model][value=datacycle-medium][data-ai-cockpit-model]'
      assert_select '[aria-controls=ac-model-menu]', false
      assert_select '#ac-model-menu', false
      # the selects only set the hidden field (javascripts/ai_cockpit/composer.js), so that one model goes along
      assert_select 'select[name]', false
      assert_select 'label.ac-model-select.ac-desktop-only', text: /\AModell/ do
        assert_select 'select[data-ai-cockpit-model-select] option' do |options|
          assert_equal ['datacycle-fast', 'datacycle-medium', 'datacycle-high', 'datacycle-eu', 'datacycle-free'], options.pluck('value')
          assert_equal ['Kurzstrecke · schnelle Fragen', 'Mittelstrecke · Alltag', 'Langstrecke · Analysen', 'Europa', 'Free'], options.map(&:text)
          assert_equal [nil, 'selected', nil, nil, nil], options.pluck('selected')
        end
      end
      assert_select 'label.ac-model-select.ac-mobile-only' do
        assert_select '.ac-sr-only', text: 'Modell'
        assert_select 'select[data-ai-cockpit-model-select] option' do |options|
          assert_equal ['Kurzstrecke', 'Mittelstrecke', 'Langstrecke', 'Europa', 'Free'], options.map(&:text)
          assert_equal 'datacycle-medium', options.find { |option| option['selected'] }['value']
        end
      end
    end

    test 'on a phone a dock leads back to the composer once it scrolled away' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_with_openwebui(ai_cockpit_path)

      # javascripts/ai_cockpit/composer_dock.js shows it and takes its inert away
      assert_select '.ac-dock.ac-mobile-only[inert][data-ai-cockpit-dock] button[aria-label=?]', 'Zur Eingabe: eure Frage an das aiCockpit', text: /Fragt das aiCockpit …/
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
      # on a phone the tab bar leads to the workflows on the page, ahead of the chats
      assert_select '.ac-tab-bar a[href=?]', '#ac-workflows-title', text: 'Workflows'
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

      assert_select '.ac-tab-bar a' do |tabs|
        assert_equal(['Start', 'Workflows', 'Chats (öffnet Open WebUI)', 'Verbrauch (öffnet das Portal)'], tabs.map { |tab| tab.text.squish })
      end
      assert_select '.ac-footer a.ac-footer__portal svg use[href="#ac-logo-aihangar"]'
      assert_select '.ac-nav a[href=?]', portal, text: /Verbrauch/
      assert_select '.ac-glance-tile a[href=?]', portal
      assert_select '.ac-footer a' do |anchors|
        assert_equal [portal], anchors.pluck('href')
        assert_equal ['Zum aiHangar-Portal'], anchors.map(&:text)
      end

      with_start_page_config(links: {}) { get_with_openwebui(ai_cockpit_path, usage: monthly_usage) }

      assert_select '.ac-nav a', text: /Verbrauch/, count: 0
      assert_select '.ac-glance-tile a', false
      assert_select '.ac-footer a', false

      links = { portal: 'https://portal.example.com', help: 'https://help.example.com', privacy: '', marketplace: 'https://market.example.com', templates: '', imprint: 'https://imprint.example.com' }
      with_start_page_config(links:) { get_with_openwebui(ai_cockpit_path, usage: monthly_usage) }

      assert_select '.ac-nav a[href=?]', 'https://portal.example.com'
      assert_select '.ac-glance-tile a[href=?]', 'https://portal.example.com'
      assert_select '.ac-footer a' do |anchors|
        assert_equal ['https://imprint.example.com', 'https://help.example.com', 'https://market.example.com', 'https://portal.example.com'], anchors.pluck('href')
        assert_equal ['Impressum', 'Hilfe', 'Mehr Agenten und Workflows im aiHangar-Marktplatz', 'Zum aiHangar-Portal'], anchors.map(&:text)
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

      assert_equal ['#ac-logo', '#ac-logo-aihangar', '#ac-logo-by'], references.uniq.sort
      references.uniq.each { |reference| assert_select "svg.ac-symbols symbol#{reference}" }
      # dataCycle's yellow over coral to pixelpoint's red, as the logo handout of 13.11.2026 has it
      assert_equal ['#FFCC00', '#FF6F61', '#E5054E'], css_select('svg.ac-symbols linearGradient#ac-logo-gradient stop').pluck('stop-color')
    end

    test 'the header draws the logo itself, so that it builds the name from the right as the page loads, and the line below as wide as the name' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_with_openwebui(ai_cockpit_path)

      assert_select '.ac-header__brand' do
        assert_select 'svg.ac-header__logo use', false
        assert_select 'svg.ac-header__logo path.ac-logo__arrow + path.ac-logo__spark + path.ac-logo__letter'
        assert_equal((0..8).to_a, css_select('svg.ac-header__logo path.ac-logo__letter').map { |letter| letter['class'][/--(\d)/, 1].to_i }.uniq.sort)
        assert_select 'svg.ac-by use[href="#ac-logo-by"]'
      end
    end

    test "the tab shows the aiCockpit's app icon rather than dataCycle's favicon" do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_with_openwebui(ai_cockpit_path)

      assert_select 'head link[rel=icon][type="image/svg+xml"][href*="ai_cockpit/aicockpit-app-icon.svg"]'
      assert_select 'head link[rel=icon][type="image/png"][sizes="32x32"][href*="ai_cockpit/aicockpit-app-icon-32.png"]'
      assert_select 'head link[rel=apple-touch-icon][sizes="180x180"][href*="ai_cockpit/aicockpit-app-icon-180.png"]'
      assert_select 'head link[href*=Favicon]', false
    end

    test 'every svg holds its size until the stylesheet at the end of the page arrives' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_with_openwebui(ai_cockpit_path, usage: monthly_usage)

      assert_select 'svg.ac-gauge__scale'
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

    test '"Auf einen Blick" shows beside the chats what the OpenRouter key spent of its monthly limit, on the Skala of the demo' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      travel_to(Time.zone.local(2026, 10, 27, 12)) { get_with_openwebui(ai_cockpit_path, usage: monthly_usage) }

      portal = 'https://portal.ai-platform.datacycle.app'

      assert_select '.ac-tiles > aside#ac-glance.ac-glance-tile[data-ac-rise] + turbo-frame#ai-cockpit-chats'
      assert_select 'aside#ac-glance[aria-labelledby=ac-glance-title]' do
        assert_select '.ac-tile__header h2#ac-glance-title', text: 'Auf einen Blick'
        assert_select '.ac-tile__header a[href=?]', portal, text: 'Verbrauch'
        assert_select 'a.ac-glance__usage[href=?]', portal do
          assert_select '.ac-gauge[role=img][aria-label=?][data-ai-cockpit-gauge=62]', '62 Prozent des Monatsbudgets verbraucht' do
            # 32 ticks lit up to the value, the zones of 60 and 85 % and the pointer on the current tick (AiCockpitHelper)
            assert_select 'svg.ac-gauge__scale line.ac-gauge__tick', 32
            assert_select 'line.ac-gauge__tick--on', 20
            assert_select 'line.ac-gauge__tick--current', 1
            assert_select 'path.ac-gauge__zone', 3
            assert_select 'path.ac-gauge__pointer[transform=?]', 'rotate(19.69 100 100)'
            assert_select '.ac-gauge__value', text: '62 %'
          end
          assert_select '.ac-glance__what .ac-desktop-only', text: 'im Oktober'
          assert_select '.ac-glance__what .ac-mobile-only', text: 'im Okt.'
          assert_select '.ac-glance__go', text: 'Verbrauch ansehen'
        end
      end
      assert_no_match(/\$/, css_select('.ac-glance-tile').text)

      with_start_page_config(links: {}) { get_with_openwebui(ai_cockpit_path, usage: DataCycleCore::OpenRouterUsage::Usage.new(21.0, 20.0, 'monthly')) }

      assert_select 'aside#ac-glance a', false
      assert_select 'div.ac-glance__usage .ac-gauge' do
        assert_select 'line.ac-gauge__tick--on', 32
        assert_select '.ac-gauge__value', text: '105 %'
      end
    end

    test '"Auf einen Blick" shows what a key without a limit spent this month, on the Skala without zones or a sweep' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      travel_to(Time.zone.local(2026, 11, 16, 12)) { get_with_openwebui(ai_cockpit_path, usage: DataCycleCore::OpenRouterUsage::Usage.new(12.4, nil, 'monthly')) }

      assert_select 'aside#ac-glance a.ac-glance__usage' do
        assert_select '.ac-gauge.ac-gauge--amount[role=img][aria-label=?]', '12,40 $ verbraucht' do |gauges|
          assert_not gauges.first.key?('data-ai-cockpit-gauge')
        end
        assert_select 'line.ac-gauge__tick', 32
        assert_select '.ac-gauge__tick--on, .ac-gauge__zone, .ac-gauge__pointer', false
        assert_select '.ac-gauge__value', text: '12,40 $'
        assert_select '.ac-glance__what .ac-desktop-only', text: 'im November'
      end
    end

    # the workflows tile's frame replaces the placeholder once it knows the next run
    test '"Auf einen Blick" stays out without the OpenRouter key and while it does not answer, until the workflows have loaded' do
      grant_ai_cockpit(@tester)
      sign_in(@tester)

      get_with_openwebui(ai_cockpit_path, usage: nil)

      assert_response :success
      assert_select '.ac-glance-tile', false
      assert_select '.ac-tiles > #ac-glance[hidden]:empty'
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
