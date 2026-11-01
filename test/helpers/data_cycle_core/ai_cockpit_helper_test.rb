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

    test 'the gauge fills nothing at 0 %, takes the long way round past 75 % and ends on the track at 100 %' do
      assert_nil ai_cockpit_gauge_fill_path(0)
      assert_equal 'M34.2 134 A76 76 0 0 1 100.0 20.0', ai_cockpit_gauge_fill_path(50)
      assert_equal 'M34.2 134 A76 76 0 1 1 165.8 134.0', ai_cockpit_gauge_fill_path(100)
      assert_equal ai_cockpit_gauge_fill_path(100), ai_cockpit_gauge_fill_path(140)
    end

    test 'the usage is named after the period its limit resets after, the month in UTC' do
      labels = travel_to(Time.utc(2026, 10, 31, 23, 30)) do
        ['monthly', 'weekly', 'daily', nil].map { |period| ai_cockpit_usage_labels(DataCycleCore::OpenRouterUsage::Usage.new(62.0, 100.0, period)) }
      end

      assert_equal ['Token im Oktober', 'Token diese Woche', 'Token heute', 'Token bisher'], labels.pluck(:headline)
      assert_equal ['vom Monatsbudget', 'vom Wochenbudget', 'vom Tagesbudget', 'vom Budget'], labels.pluck(:budget)
      assert_equal '62 Prozent des Wochenbudgets verbraucht', labels.second[:gauge]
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

    test 'an icon is an SVG hidden from assistive technology, in the size asked for' do
      svg = Nokogiri::HTML5.fragment(ai_cockpit_icon(:check, size: 14, class: 'ac-chip__check')).at_css('svg')

      assert_equal(['14', '14', 'true', 'ac-chip__check'], ['width', 'height', 'aria-hidden', 'class'].map { |name| svg[name] })
      assert_equal 'M20 6 9 17l-5-5', svg.at_css('path')['d']
    end
  end
end
