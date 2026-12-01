# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class AiCockpitHelperTest < ActionView::TestCase
    include DataCycleCore::AiCockpitHelper

    test 'the greeting changes at 11:00 and at 18:00, and the small hours count as morning' do
      greetings = ['00:30', '10:59', '11:00', '17:59', '18:00'].map do |time|
        ai_cockpit_greeting('Anna', now: Time.zone.parse("2026-10-27 #{time}"))
      end

      assert_equal ['Guten Morgen, Anna.', 'Guten Morgen, Anna.', 'Guten Tag, Anna.', 'Guten Tag, Anna.', 'Guten Abend, Anna.'], greetings
    end

    # the demo's Skala (16.11.2026), whose geometry its own SVG pins: ticks from (24.09, 96.27) to (175.91, 96.27)
    test 'the Skala draws 32 ticks on a half circle, lit up to the value, the last lit one current' do
      ticks = ai_cockpit_gauge_ticks(62)

      assert_equal 32, ticks.size
      assert_equal ['24.09', '96.27', '6.11', '95.39'], ticks.first.values_at(:x1, :y1, :x2, :y2)
      assert_equal ['175.91', '96.27', '193.89', '95.39'], ticks.last.values_at(:x1, :y1, :x2, :y2)
      assert_equal [20, 19], [ticks.count { |tick| tick[:on] }, ticks.index { |tick| tick[:current] }]
      assert_equal([0, 32, 32, 0], [0, 100, 140, nil].map { |percent| ai_cockpit_gauge_ticks(percent).count { |tick| tick[:on] } })
    end

    test 'the zones of the Skala end at 60 and 85 %, and its pointer stands on the current tick' do
      assert_equal [:ok, :warn, :bad], ai_cockpit_gauge_zones.keys
      assert_equal ['M31.05 97.40 A69 69 0 0 1 117.58 33.28', 'M125.00 35.69 A69 69 0 0 1 159.61 65.25', 'M163.15 72.20 A69 69 0 0 1 168.95 97.40'], ai_cockpit_gauge_zones.values
      assert_equal 'rotate(19.69 100 100)', ai_cockpit_gauge_pointer(62)
      assert_nil ai_cockpit_gauge_pointer(0)
    end

    test 'the gauge says the period its limit resets after, the month in UTC, which a phone shortens' do
      labels = travel_to(Time.utc(2026, 10, 31, 23, 30)) do
        ['monthly', 'weekly', 'daily', nil].map { |period| ai_cockpit_usage_labels(DataCycleCore::OpenRouterUsage::Usage.new(62.0, 100.0, period)) }
      end

      assert_equal ['im Oktober', 'diese Woche', 'heute', 'insgesamt'], labels.pluck(:what)
      assert_equal ['im Okt.', 'diese Woche', 'heute', 'insgesamt'], labels.pluck(:what_short)
      assert_equal '62 Prozent des Wochenbudgets verbraucht', labels.second[:gauge]

      shortened = [3, 5, 6, 7].map { |month| travel_to(Time.utc(2026, month, 15)) { ai_cockpit_usage_labels(DataCycleCore::OpenRouterUsage::Usage.new(1.0, 2.0, 'monthly'))[:what_short] } }

      assert_equal ['im März', 'im Mai', 'im Juni', 'im Juli'], shortened
    end

    test 'without a limit the gauge tells in dollars what the key spent in the month, the month in UTC' do
      labels = travel_to(Time.utc(2026, 10, 31, 23, 30)) { ai_cockpit_usage_labels(DataCycleCore::OpenRouterUsage::Usage.new(1234.5, nil, 'monthly')) }

      assert_equal({ what: 'im Oktober', what_short: 'im Okt.', gauge: '1.234,50 $ verbraucht' }, labels)
    end

    test 'the chats tile offers the first question to try, unless the configuration names one of its own' do
      start_page = DataCycleCore::Feature::AiCockpit.start_page

      assert_equal 3, ai_cockpit_example_prompts.size
      assert_equal 'Welche Veranstaltungen laufen am Wochenende?', ai_cockpit_example_prompt

      DataCycleCore::Feature::AiCockpit.stub(:start_page, start_page.merge(example_prompts: [{ de: 'Erste Frage', en: 'First question' }, ''])) do
        assert_equal ['Erste Frage'], ai_cockpit_example_prompts
        assert_equal 'Erste Frage', ai_cockpit_example_prompt
      end
      DataCycleCore::Feature::AiCockpit.stub(:start_page, start_page.merge(example_prompt: { de: 'Eigene Frage' })) do
        assert_equal 'Eigene Frage', ai_cockpit_example_prompt
      end
      DataCycleCore::Feature::AiCockpit.stub(:start_page, start_page.merge(example_prompts: nil)) do
        assert_nil ai_cockpit_example_prompt
      end
    end

    test 'a text of the configuration is one for every locale or one per locale, the first for a locale without its own' do
      text = { de: 'Event-Daten prüfen', en: 'Check event data' }

      assert_equal ['dataCycle', 'Event-Daten prüfen', 'Check event data', 'Event-Daten prüfen'], [
        ai_cockpit_config_text('dataCycle'),
        I18n.with_locale(:de) { ai_cockpit_config_text(text) },
        I18n.with_locale(:en) { ai_cockpit_config_text(text) },
        I18n.with_locale(:en) { ai_cockpit_config_text(text.except(:en)) }
      ]
    end

    # the cases of the prototype's lib/time.test.ts, on a Thursday at 8:00
    test 'a time is said the shorter the closer it is: minutes and hours today, then the weekday, then the date' do
      now = Time.zone.local(2026, 10, 22, 8)
      cases = {
        '2026-10-22 07:59:30' => 'gerade eben',
        '2026-10-22 07:48' => 'vor 12 Min.',
        '2026-10-22 06:00' => 'vor 2 Std.',
        '2026-10-21 16:30' => 'Gestern',
        '2026-10-19 14:00' => 'Mo.',
        '2026-10-16 09:00' => 'Fr.',
        '2026-10-15 09:00' => '15. Okt.',
        '2026-05-12 11:00' => '12. Mai',
        '2025-10-12 11:00' => '12. Okt. 2025'
      }

      assert_equal(cases, cases.to_h { |time, _| [time, ai_cockpit_time_ago(Time.zone.parse(time), now:)] })
      assert_equal 'Oct 15', I18n.with_locale(:en) { ai_cockpit_time_ago(Time.zone.parse('2026-10-15 09:00'), now:) }
    end

    test 'a chat opens in Open WebUI by its id' do
      chat = DataCycleCore::OpenWebuiChats::Chat.new(id: '3f2b9c1e-7acc-4ce5-b0e6-59e8bbef5e2d')

      stub(:ai_cockpit_openwebui_url, 'https://ai.example.com') do
        assert_equal 'https://ai.example.com/c/3f2b9c1e-7acc-4ce5-b0e6-59e8bbef5e2d', ai_cockpit_chat_url(chat)
      end
    end
  end
end
