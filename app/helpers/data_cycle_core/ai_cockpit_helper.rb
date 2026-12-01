# frozen_string_literal: true

module DataCycleCore
  # The views of DataCycleCore::AiCockpitController. A part of the start page shows only to whoever
  # holds the permission it needs: the composer and the chats to who may chat in Open WebUI, the
  # workflows to who may work in n8n.
  module AiCockpitHelper
    # where the footer's switch keeps the user's choice of light or dark in the browser's localStorage
    THEME_STORAGE_KEY = 'dc-ai-cockpit-theme'
    # where the workflows tile keeps the user's choice of tiles or a list (javascripts/ai_cockpit/workflows_view.js)
    WORKFLOWS_VIEW_STORAGE_KEY = 'dc-ai-cockpit-workflows-view'
    # the composer's model menu holds the four routes of the demo; more models come in native selects
    # (ai_cockpit/_model_select.html.erb), as the demo's ModelSelect does
    MODEL_MENU_SIZE = 4
    # the ticks of the gauge, the demo's Skala (#ai_cockpit_gauge_ticks)
    GAUGE_TICKS = 32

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

    # @param path [String] as for #ai_cockpit_n8n_path
    # @return [String] the same as an absolute URL, which the JSON of the tiles hands a client that
    #   shows them on a site of its own (AiCockpitAccessTokenStrategy)
    def ai_cockpit_n8n_url(path)
      "#{request.base_url}#{ai_cockpit_n8n_path(path)}"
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

    # The model the composer starts on: the one the configuration marks as :default:, or else the
    # first, so that its menu always names the model a chat begins with.
    #
    # @param models [Array<Hash>] the start page's :models
    # @return [Hash, nil] nil without models
    def ai_cockpit_default_model(models)
      models.find { |model| model[:default] } || models.first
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

    # @return [String, nil] the prompt the chats tile offers while the user has no chats: the
    #   configuration's :example_prompt:, or else the first of its questions to try, nil without either
    def ai_cockpit_example_prompt
      ai_cockpit_config_text(DataCycleCore::Feature::AiCockpit.start_page[:example_prompt]).presence || ai_cockpit_example_prompts.first
    end

    # @return [Array<String>] the questions to try (:example_prompts:) in the user's locale, which a
    #   first visit finds below the composer
    def ai_cockpit_example_prompts
      ai_cockpit_config_list(:example_prompts).map { |prompt| ai_cockpit_config_text(prompt) }.compact_blank
    end

    # The places beside the start page the header links, which the mobile tab bar links as well but
    # for the workflows, which it leads to on the page.
    #
    # @return [Array<Hash>] key, label, url, hint for assistive technology and icon of each
    def ai_cockpit_nav_items
      [
        ({ key: :chats, label: t('data_cycle_core.ai_cockpit.nav.chats'), url: ai_cockpit_openwebui_url, hint: t('data_cycle_core.ai_cockpit.nav.opens_open_webui'), icon: :chats } if ai_cockpit_openwebui_url),
        ({ key: :workflows, label: t('data_cycle_core.ai_cockpit.nav.workflows'), url: new_n8n_session_path, hint: t('data_cycle_core.ai_cockpit.nav.opens_n8n'), icon: :flow_arrow } if ai_cockpit_workflows?),
        ({ key: :usage, label: t('data_cycle_core.ai_cockpit.nav.usage'), url: ai_cockpit_link(:portal), hint: t('data_cycle_core.ai_cockpit.nav.opens_portal'), icon: :chart_bar } if ai_cockpit_link(:portal))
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

    # Names the period the gauge's value is of, after the one the limit resets after, or the month a key
    # without a limit spent its dollars in. OpenRouter counts both periods in UTC, so the month is UTC's
    # as well. A phone shortens a month longer than four letters, as the demo does: "im Nov.", but "im Mai".
    #
    # @param usage [DataCycleCore::OpenRouterUsage::Usage]
    # @return [Hash{Symbol => String}] what the gauge's value is of, below it, at full length and on a phone,
    #   and the gauge's text for assistive technology, e.g. "im Oktober", "im Okt." and "62 Prozent des
    #   Monatsbudgets verbraucht", or "12,40 $ verbraucht" without a limit
    def ai_cockpit_usage_labels(usage)
      month = l(Time.current.utc.to_date, format: '%B')
      period = usage.period.presence_in(['monthly', 'weekly', 'daily']) || 'total'
      scope = "data_cycle_core.ai_cockpit.glance.usage.#{usage.limit ? period : 'unlimited'}"

      {
        what: t("#{scope}.what", month:),
        what_short: t("#{scope}.what", month: month.length > 4 ? "#{month.first(3)}." : month),
        gauge: t("#{scope}.gauge", percent: usage.percent, amount: ai_cockpit_dollars(usage.spent), month:)
      }
    end

    # @param amount [Numeric] US dollars, as OpenRouter's credits count
    # @return [String] e.g. "12,40 $", in the number format of the locale, which core's English shares
    def ai_cockpit_dollars(amount)
      number_to_currency(amount, unit: '$')
    end

    # The ticks of the gauge, the demo's Skala of 16.11.2026: GAUGE_TICKS lines on a half circle around
    # (100, 100) in a viewBox of 200 × 144, from 76 to 94 out, the left end first. Those up to the value
    # are lit, the last of them current, where the pointer stands; javascripts/ai_cockpit/gauge_sweep.js
    # lights them the same way as it sweeps.
    #
    # @param percent [Numeric, nil] e.g. 62, or nil for a key without a limit, which lights none
    # @return [Array<Hash>] x1, y1, x2 and y2 as the SVG takes them, and whether the tick is on and current
    def ai_cockpit_gauge_ticks(percent)
      lit = ai_cockpit_gauge_lit(percent)

      Array.new(GAUGE_TICKS) do |index|
        (x1, y1), (x2, y2) = [76, 94].map { |radius| ai_cockpit_gauge_point((index + 0.5) / GAUGE_TICKS, radius) }
        { x1:, y1:, x2:, y2:, on: index < lit, current: index == lit - 1 }
      end
    end

    # The zones inside the ticks, as the demo's Skala presets them: green up to 60 %, yellow up to 85 %,
    # red beyond, apart by the round ends of their lines.
    #
    # @return [Hash{Symbol => String}] the path of each zone, by the budget's state it stands for
    def ai_cockpit_gauge_zones
      { ok: [0.012, 0.582], warn: [0.618, 0.832], bad: [0.868, 0.988] }.transform_values do |from, to|
        "M#{ai_cockpit_gauge_point(from, 69).join(' ')} A69 69 0 0 1 #{ai_cockpit_gauge_point(to, 69).join(' ')}"
      end
    end

    # @param percent [Numeric, nil]
    # @return [String, nil] the transform that turns the pointer, drawn at the top, onto the current tick
    #   (#ai_cockpit_gauge_ticks), nil while no tick is lit
    def ai_cockpit_gauge_pointer(percent)
      lit = ai_cockpit_gauge_lit(percent)
      format('rotate(%.2f 100 100)', (((lit - 0.5) / GAUGE_TICKS) - 0.5) * 180) if lit.positive?
    end

    private

    # @return [Integer] how many ticks the percent lights, all of them beyond the limit
    def ai_cockpit_gauge_lit(percent)
      return 0 if percent.nil?

      (percent.to_f.clamp(0, 100) / 100 * GAUGE_TICKS).round
    end

    # @param share [Float] where on the half circle, 0 at the left end, 1 at the right one
    # @return [Array(String, String)] x and y of that point at the radius, as the SVG takes them
    def ai_cockpit_gauge_point(share, radius)
      angle = (180 + (180 * share)) * Math::PI / 180
      [100 + (radius * Math.cos(angle)), 100 + (radius * Math.sin(angle))].map { |coordinate| format('%.2f', coordinate) }
    end
  end
end
