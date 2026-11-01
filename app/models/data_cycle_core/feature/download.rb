# frozen_string_literal: true

module DataCycleCore
  module Feature
    class Download < Base
      class << self
        def allowed?(content, download_scopes = [:content])
          return false unless enabled?
          return false unless dependencies_enabled?
          return false unless configuration.dig(:downloader, *download_scopes, :enabled)
          return false unless configuration.dig(:downloader, *download_scopes, content&.model_name&.param_key, :enabled)
          return false unless enabled_serializers_for_download(content, download_scopes).size.positive?

          return configuration(content)['allowed'] && dependencies_allowed?(content) if content.is_a?(DataCycleCore::Thing) && content_scope?(download_scopes)

          true
        end

        # The formats +content+ may be downloaded in: none unless #allowed? (feature, scope and, for a
        # single content, the template's release), else those enabled for the scope. The /downloads
        # routes, the API v4 downloads and the MCP download tool ask this or #downloadable_as?; the
        # backend's download actions get #allowed? through their :download abilities instead.
        #
        # @param content [DataCycleCore::Thing, DataCycleCore::WatchList, DataCycleCore::StoredFilter]
        # @param download_scopes [Symbol, Array<Symbol>] :content or [:archive, :zip]
        # @return [Array<String>]
        def downloadable_formats(content, download_scopes)
          return [] unless allowed?(content, download_scopes)

          enabled_serializers_for_download(content, download_scopes).keys
        end

        # Whether +content+ may be downloaded in all of +serializers+ (see #downloadable_formats).
        #
        # @param content [DataCycleCore::Thing, DataCycleCore::WatchList, DataCycleCore::StoredFilter]
        # @param download_scopes [Symbol, Array<Symbol>] :content or [:archive, :zip]
        # @param serializers [String, Array<String>, nil] a blank list is never downloadable
        # @return [Boolean]
        def downloadable_as?(content, download_scopes, serializers)
          serializers = Array.wrap(serializers).map(&:to_s)

          serializers.present? && (serializers - downloadable_formats(content, download_scopes)).empty?
        end

        def enabled_serializers_for_download(content, download_scopes = [:content])
          available_serializers = if content.is_a?(DataCycleCore::Thing) && content_scope?(download_scopes)
                                    DataCycleCore::Feature::Serialize.available_serializers(content)
                                  else
                                    DataCycleCore::Feature::Serialize.available_serializers
                                  end

          available_download_serializers = configuration.dig(:downloader, *download_scopes, content&.model_name&.param_key, :serializers) || {}
          # archive download inherit serializers from downloader.content.thing.serializers
          available_download_serializers = (configuration.dig(:downloader, :content, :thing, :serializers) || {}).merge(available_download_serializers) unless content_scope?(download_scopes)
          available_download_serializers.select { |k, v| v.present? && available_serializers[k].present? }
        end

        def enabled_serializers_for_download?(content, download_scopes, serializers)
          serializers.each do |serializer|
            return false unless enabled_serializer_for_download?(content, download_scopes, serializer)
          end

          true
        end

        def enabled_serializer_for_download?(content, download_scopes, serializer)
          enabled_serializers_for_download(content, download_scopes)&.dig(serializer).present?
        end

        def mandatory_serializers_for_download(content, download_scopes)
          return [] unless allowed?(content, download_scopes)

          available_serializers = DataCycleCore::Feature::Serialize.available_serializers
          configuration
            .dig(:downloader, *download_scopes, content&.model_name&.param_key, :mandatory_serializers)
            &.select { |k, v| v.present? && available_serializers[k].present? } || {}
        end

        def confirmation_required?(content = nil)
          configuration(content).dig('confirmation', 'required').to_s == 'true'
        end

        private

        # Callers pass the scope as :content or [:content]. Mongoid defines Symbol#first (a query key),
        # so `:content.first == :content` is false and would skip the template's own download release.
        def content_scope?(download_scopes)
          Array.wrap(download_scopes).first == :content
        end
      end
    end
  end
end
