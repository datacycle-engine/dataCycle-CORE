# frozen_string_literal: true

module DataCycleCore
  module Feature
    class ReportGenerator < Base
      class << self
        # The identifier arrives from a request param or a rake argument, so it can name a report
        # this instance does not enable.
        #
        # @param identifier [String] the report key, e.g. 'downloads_popular'
        # @param content [DataCycleCore::Thing, nil] the content a content report runs on, nil for a
        #   global report
        # @return [Array(String, Hash), nil] the report's class name and default params, nil for a
        #   report this instance does not enable
        def by_identifier(identifier, content = nil)
          definition(identifier, content)&.values_at('class', 'params')
        end

        # Whether a report may be downloaded in a format, which its `allowed_formats` lists,
        # e.g. ['csv', 'tsv', 'json', 'xlsx'].
        #
        # @param identifier [String] the report key, e.g. 'downloads_popular'
        # @param format [String] the requested format, e.g. 'xlsx'
        # @param content [DataCycleCore::Thing, nil] the content a content report runs on, nil for a
        #   global report
        # @return [Boolean] false for a report this instance does not enable
        def downloadable_as?(identifier, format, content = nil)
          Array.wrap(definition(identifier, content)&.dig('allowed_formats')).include?(format.to_s)
        end

        def global_reports
          config['global'].select { |_k, v| v['enabled'] == true }
        end

        def content_reports(content)
          config(content)['content'].select { |_k, v| v['enabled'] == true }
        end

        def config(content = nil)
          configuration(content)[:config]
        end

        private

        def definition(identifier, content)
          reports = content.present? ? content_reports(content) : global_reports
          reports[identifier]
        end
      end
    end
  end
end
