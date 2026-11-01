# frozen_string_literal: true

module DataCycleCore
  # The views of DataCycleCore::AiCockpitController. A part of the start page shows only to whoever
  # holds the permission it needs: the composer and the chats to who may chat in Open WebUI, the
  # workflows to who may work in n8n.
  module AiCockpitHelper
    # where the footer's switch keeps the user's choice of light or dark in the browser's localStorage
    THEME_STORAGE_KEY = 'dc-ai-cockpit-theme'

    # The Lucide icons (https://lucide.dev, ISC license) the start page draws, plus the workflow
    # graph of the prototype, as the elements of a 24 × 24 SVG.
    AI_COCKPIT_ICONS = {
      arrow_right: [[:path, { d: 'M5 12h14' }], [:path, { d: 'm12 5 7 7-7 7' }]],
      arrow_up_right: [[:path, { d: 'M7 7h10v10' }], [:path, { d: 'M7 17 17 7' }]],
      calendar: [[:path, { d: 'M8 2v3' }], [:path, { d: 'M16 2v3' }], [:rect, { x: 3, y: 3, width: 18, height: 18, rx: 2 }], [:path, { d: 'M3 9h18' }]],
      check: [[:path, { d: 'M20 6 9 17l-5-5' }]],
      chevron_right: [[:path, { d: 'm9 18 6-6-6-6' }]],
      cloud_off: [[:path, { d: 'M10.94 5.274A7 7 0 0 1 15.71 10h1.79a4.5 4.5 0 0 1 4.222 6.057' }], [:path, { d: 'M18.796 18.81A4.5 4.5 0 0 1 17.5 19H9A7 7 0 0 1 5.79 5.78' }], [:path, { d: 'm2 2 20 20' }]],
      gauge: [[:path, { d: 'm12 14 4-4' }], [:path, { d: 'M3.34 19a10 10 0 1 1 17.32 0' }]],
      house: [[:path, { d: 'M15 21v-8a1 1 0 0 0-1-1h-4a1 1 0 0 0-1 1v8' }], [:path, { d: 'M3 10a2 2 0 0 1 .709-1.528l7-6a2 2 0 0 1 2.582 0l7 6A2 2 0 0 1 21 10v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z' }]],
      laptop: [[:path, { d: 'M18 5a2 2 0 0 1 2 2v8.526a2 2 0 0 0 .212.897l1.068 2.127a1 1 0 0 1-.9 1.45H3.62a1 1 0 0 1-.9-1.45l1.068-2.127A2 2 0 0 0 4 15.526V7a2 2 0 0 1 2-2z' }], [:path, { d: 'M20.054 15.987H3.946' }]],
      loader_circle: [[:path, { d: 'M21 12a9 9 0 1 1-6.219-8.56' }]],
      moon: [[:path, { d: 'M12 3a6 6 0 0 0 9 9 9 9 0 1 1-9-9Z' }]],
      message_square: [[:path, { d: 'M22 17a2 2 0 0 1-2 2H6.828a2 2 0 0 0-1.414.586l-2.202 2.202A.71.71 0 0 1 2 21.286V5a2 2 0 0 1 2-2h16a2 2 0 0 1 2 2z' }]],
      message_square_text: [[:path, { d: 'M22 17a2 2 0 0 1-2 2H6.828a2 2 0 0 0-1.414.586l-2.202 2.202A.71.71 0 0 1 2 21.286V5a2 2 0 0 1 2-2h16a2 2 0 0 1 2 2z' }], [:path, { d: 'M7 11h10' }], [:path, { d: 'M7 15h6' }], [:path, { d: 'M7 7h8' }]],
      pause: [[:rect, { x: 14, y: 3, width: 5, height: 18, rx: 1 }], [:rect, { x: 5, y: 3, width: 5, height: 18, rx: 1 }]],
      play: [[:path, { d: 'M5 5a2 2 0 0 1 3.008-1.728l11.997 6.998a2 2 0 0 1 .003 3.458l-12 7A2 2 0 0 1 5 19z' }]],
      plus: [[:path, { d: 'M5 12h14' }], [:path, { d: 'M12 5v14' }]],
      refresh_cw: [[:path, { d: 'M3 12a9 9 0 0 1 9-9 9.75 9.75 0 0 1 6.74 2.74L21 8' }], [:path, { d: 'M21 3v5h-5' }], [:path, { d: 'M21 12a9 9 0 0 1-9 9 9.75 9.75 0 0 1-6.74-2.74L3 16' }], [:path, { d: 'M8 16H3v5' }]],
      sparkle: [[:path, { d: 'M11.017 2.814a1 1 0 0 1 1.966 0l1.051 5.558a2 2 0 0 0 1.594 1.594l5.558 1.051a1 1 0 0 1 0 1.966l-5.558 1.051a2 2 0 0 0-1.594 1.594l-1.051 5.558a1 1 0 0 1-1.966 0l-1.051-5.558a2 2 0 0 0-1.594-1.594l-5.558-1.051a1 1 0 0 1 0-1.966l5.558-1.051a2 2 0 0 0 1.594-1.594z' }]],
      sun: [[:circle, { cx: 12, cy: 12, r: 4 }], [:path, { d: 'M12 2v2' }], [:path, { d: 'M12 20v2' }], [:path, { d: 'm4.93 4.93 1.41 1.41' }], [:path, { d: 'm17.66 17.66 1.41 1.41' }], [:path, { d: 'M2 12h2' }], [:path, { d: 'M20 12h2' }], [:path, { d: 'm6.34 17.66-1.41 1.41' }], [:path, { d: 'm19.07 4.93-1.41 1.41' }]],
      triangle_alert: [[:path, { d: 'm21.73 18-8-14a2 2 0 0 0-3.48 0l-8 14A2 2 0 0 0 4 21h16a2 2 0 0 0 1.73-3' }], [:path, { d: 'M12 9v4' }], [:path, { d: 'M12 17h.01' }]],
      workflow: [[:circle, { cx: 5, cy: 6, r: 2 }], [:circle, { cx: 19, cy: 6, r: 2 }], [:circle, { cx: 12, cy: 18, r: 2 }], [:path, { d: 'M7 6h10M6 8l5 8M18 8l-5 8' }]],
      x: [[:path, { d: 'M18 6 6 18' }], [:path, { d: 'm6 6 12 12' }]],
      zap: [[:path, { d: 'M4 14a1 1 0 0 1-.78-1.63l9.9-10.2a.5.5 0 0 1 .86.46l-1.92 6.02A1 1 0 0 0 13 10h7a1 1 0 0 1 .78 1.63l-9.9 10.2a.5.5 0 0 1-.86-.46l1.92-6.02A1 1 0 0 0 11 14z' }]]
    }.freeze

    # @param name [Symbol] a key of AI_COCKPIT_ICONS
    # @param size [Integer] width and height in px
    # @param stroke_width [Numeric]
    # @param ** further attributes of the <svg>, e.g. class:
    # @return [ActiveSupport::SafeBuffer] an <svg> hidden from assistive technology, which the text
    #   beside it names
    def ai_cockpit_icon(name, size: 16, stroke_width: 2, **)
      elements = AI_COCKPIT_ICONS.fetch(name).map { |element, attributes| tag.public_send(element, **attributes) }

      tag.svg(
        safe_join(elements),
        width: size,
        height: size,
        viewBox: '0 0 24 24',
        fill: 'none',
        stroke: 'currentColor',
        'stroke-width': stroke_width,
        'stroke-linecap': 'round',
        'stroke-linejoin': 'round',
        aria: { hidden: true },
        **
      )
    end

    # openwebui_chat also gates the sign in to Open WebUI (DataCycleCore::OauthClient), so the page
    # links Open WebUI only for whoever may sign in there.
    #
    # @return [String, nil] where the composer and the chat links lead, e.g. https://ai.example.com, or
    #   nil for whoever may not chat or where Open WebUI has no address
    def ai_cockpit_openwebui_url
      DataCycleCore::Feature::AiCockpit.openwebui_url if can?(:show, :openwebui_chat)
    end

    # @param chat [DataCycleCore::OpenWebuiChats::Chat]
    # @return [String] e.g. https://ai.example.com/c/3f2b…
    def ai_cockpit_chat_url(chat)
      "#{ai_cockpit_openwebui_url}/c/#{ERB::Util.url_encode(chat.id)}"
    end

    # @return [Boolean] whether the workflows of n8n show
    def ai_cockpit_workflows?
      can?(:show, :n8n_workflows)
    end

    # @param path [String] a page of n8n below its own path, e.g. "workflow/abc123"
    # @return [String] that page behind the sign in to n8n, which signs in whoever opens it
    def ai_cockpit_n8n_path(path)
      new_n8n_session_path(return_to: "#{DataCycleCore::Feature::AiCockpit.n8n_path}#{path}")
    end

    # @return [String] the n8n editor with an empty workflow, behind the sign in to n8n
    def ai_cockpit_new_workflow_path
      ai_cockpit_n8n_path('workflow/new')
    end

    # A list of the start page's configuration (features.yml, ai_cockpit.start_page). A project that
    # empties one leaves a key without a value, which YAML reads as nil.
    #
    # @param key [Symbol] e.g. :models
    # @return [Array]
    def ai_cockpit_config_list(key)
      Array.wrap(DataCycleCore::Feature::AiCockpit.start_page[key])
    end

    # A label or prompt of the start page's configuration: one text for every locale, or one per locale,
    # of which a locale without its own takes the first.
    #
    # @param text [String, Hash, nil] e.g. "dataCycle" or { de: "Event-Daten prüfen", en: "Check event data" }
    # @return [String, nil] in the locale the page renders in
    def ai_cockpit_config_text(text)
      return text unless text.is_a?(::Hash)

      text.with_indifferent_access.fetch(I18n.locale) { text.values.first }
    end

    # @param key [Symbol] e.g. :portal
    # @return [String, nil] the link the start page's configuration sets, nil where a project leaves
    #   it empty
    def ai_cockpit_link(key)
      DataCycleCore::Feature::AiCockpit.start_page.dig(:links, key).presence
    end

    # @return [String, nil] the prompt the chats tile offers while the user has no chats, nil where a
    #   project leaves it empty
    def ai_cockpit_example_prompt
      ai_cockpit_config_text(DataCycleCore::Feature::AiCockpit.start_page[:example_prompt])
    end

    # The header and the mobile tab bar link the same places beside the start page.
    #
    # @return [Array<Hash>] label, url, hint for assistive technology and icon of each
    def ai_cockpit_nav_items
      [
        ({ label: t('data_cycle_core.ai_cockpit.nav.chats'), url: ai_cockpit_openwebui_url, hint: t('data_cycle_core.ai_cockpit.nav.opens_open_webui'), icon: :message_square } if ai_cockpit_openwebui_url),
        ({ label: t('data_cycle_core.ai_cockpit.nav.workflows'), url: new_n8n_session_path, hint: t('data_cycle_core.ai_cockpit.nav.opens_n8n'), icon: :workflow } if ai_cockpit_workflows?),
        ({ label: t('data_cycle_core.ai_cockpit.nav.usage'), url: ai_cockpit_link(:portal), hint: t('data_cycle_core.ai_cockpit.nav.opens_portal'), icon: :gauge } if ai_cockpit_link(:portal))
      ].compact
    end

    # "Guten Morgen" until 10:59, "Guten Tag" until 17:59, "Guten Abend" after that, so that 0:00 to
    # 4:59 is morning too.
    #
    # @param name [String]
    # @param now [ActiveSupport::TimeWithZone]
    # @return [String]
    def ai_cockpit_greeting(name, now: Time.zone.now)
      case now.hour
      when 0...11 then t('data_cycle_core.ai_cockpit.greeting.morning', name:)
      when 11...18 then t('data_cycle_core.ai_cockpit.greeting.day', name:)
      else t('data_cycle_core.ai_cockpit.greeting.evening', name:)
      end
    end

    # How long ago something happened, the shorter the closer: minutes and hours on the same day, the
    # weekday within a week, the date before that, with the year only for an earlier one. The
    # prototype's lib/time.ts says it the same way.
    #
    # @param time [ActiveSupport::TimeWithZone]
    # @param now [ActiveSupport::TimeWithZone]
    # @return [String] e.g. "vor 12 Min.", "Gestern", "Mo.", "12. Okt." or "12. Okt. 2025"
    def ai_cockpit_time_ago(time, now: Time.zone.now)
      seconds = now - time
      return t('data_cycle_core.ai_cockpit.time.just_now') if seconds < 60
      return t('data_cycle_core.ai_cockpit.time.minutes_ago', count: (seconds / 60).floor) if seconds < 3600

      days = (now.to_date - time.to_date).to_i
      return t('data_cycle_core.ai_cockpit.time.hours_ago', count: (seconds / 3600).floor) if days.zero?
      return t('data_cycle_core.ai_cockpit.time.yesterday') if days == 1
      return t('data_cycle_core.ai_cockpit.time.weekdays')[time.wday] if days <= 6

      month = t('data_cycle_core.ai_cockpit.time.months')[time.month - 1]
      return t('data_cycle_core.ai_cockpit.time.day_month', day: time.day, month:) if time.year == now.year

      t('data_cycle_core.ai_cockpit.time.day_month_year', day: time.day, month:, year: time.year)
    end

    # Names the usage after the period its limit resets after. OpenRouter counts the periods of a limit
    # in UTC, so the month is UTC's as well.
    #
    # @param usage [DataCycleCore::OpenRouterUsage::Usage]
    # @return [Hash{Symbol => String}] headline, budget and gauge, e.g. "Token im Oktober", "vom
    #   Monatsbudget" and "62 Prozent des Monatsbudgets verbraucht"
    def ai_cockpit_usage_labels(usage)
      period = usage.period.presence_in(['monthly', 'weekly', 'daily']) || 'total'
      scope = "data_cycle_core.ai_cockpit.glance.usage.#{period}"

      {
        headline: t("#{scope}.headline", month: l(Time.current.utc.to_date, format: '%B')),
        budget: t("#{scope}.budget"),
        gauge: t("#{scope}.gauge", percent: usage.percent)
      }
    end

    # The gauge is a 240° arc around (100, 96) with radius 76, open at the bottom, in a viewBox of
    # 200 × 144; its track starts at 150°, bottom left.
    #
    # @param percent [Numeric] e.g. 62
    # @return [String, nil] the path of the filled arc, nil at 0 %
    def ai_cockpit_gauge_fill_path(percent)
      share = percent.to_f.clamp(0, 100) / 100
      return if share.zero?

      angle = (150 + (240 * share)) * Math::PI / 180
      format('M34.2 134 A76 76 0 %<large>d 1 %<x>.1f %<y>.1f', large: 240 * share > 180 ? 1 : 0, x: 100 + (76 * Math.cos(angle)), y: 96 + (76 * Math.sin(angle)))
    end
  end
end
