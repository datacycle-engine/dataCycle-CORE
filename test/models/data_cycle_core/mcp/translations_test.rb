# frozen_string_literal: true

require 'test_helper'
require 'yaml'

module DataCycleCore
  module Mcp
    # Guards the two MCP locale files the gem ships against drifting apart.
    class TranslationsTest < DataCycleCore::TestCases::ActiveSupportTestCase
      # Languages the gem ships MCP translations for. Kept explicit so a newly added, half
      # translated one is caught here rather than reaching a client as "translation missing".
      MCP_LOCALES = [:de, :en].freeze

      # A key in only one file reaches the client as "translation missing" on the mount that runs in
      # the other language -- and no test asks for both, because the suites pick one language each.
      test 'both MCP locale files define the exact same set of keys' do
        reference, *others = MCP_LOCALES
        expected = locale_file_keys(reference)

        others.each do |locale|
          actual = locale_file_keys(locale)

          assert_equal expected, actual,
                       "#{locale}.mcp.yml differs from #{reference}.mcp.yml (only in #{reference}: " \
                       "#{(expected - actual).join(', ')}; only in #{locale}: #{(actual - expected).join(', ')})"
        end
      end

      # A placeholder the other language does not have fails LOUDLY and only there: I18n raises
      # MissingInterpolationArgument on the call, so the tool answers with an error in one language
      # and a text in the other.
      test 'interpolation placeholders are identical across both MCP locale files' do
        reference, *others = MCP_LOCALES
        expected = locale_file_placeholders(reference)

        others.each do |locale|
          assert_equal expected, locale_file_placeholders(locale),
                       "interpolation placeholders differ between #{reference}.mcp.yml and #{locale}.mcp.yml"
        end
      end

      private

      # { 'warnings.unresolved_place' => '...' } for one shipped file.
      #
      # Read from disk and not through I18n, whose backend merges every engine's and the project's
      # files into one tree: a key the gem ships in only one language still resolves there as soon
      # as any other file defines it. fetch so that a moved path errors instead of flattening nil.
      def locale_file_translations(locale)
        path = DataCycleCore::Engine.root.join('config', 'locales', "#{locale}.mcp.yml")

        flatten_translations(YAML.safe_load_file(path).fetch(locale.to_s).fetch('mcp'))
      end

      def locale_file_keys(locale)
        locale_file_translations(locale).keys.sort
      end

      def locale_file_placeholders(locale)
        locale_file_translations(locale)
          .transform_values { |value| value.to_s.scan(/%\{(\w+)\}/).flatten.sort }
          .reject { |_key, placeholders| placeholders.empty? }
      end

      def flatten_translations(hash, prefix = nil)
        hash.each_with_object({}) do |(key, value), acc|
          full = [prefix, key].compact.join('.')

          if value.is_a?(Hash)
            acc.merge!(flatten_translations(value, full))
          else
            acc[full] = value
          end
        end
      end
    end
  end
end
