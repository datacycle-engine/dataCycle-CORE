# frozen_string_literal: true

module DataCycleCore
  module Utility
    module Compute
      module Audio
        class << self
          def duration(**args)
            meta_value(args[:computed_parameters]&.values&.first, ['audio_properties', 'length'])&.to_f || args.dig(:data_hash, args[:key]) || args[:content].try(args[:key])
          end

          def meta_value(audio_id, path)
            return if audio_id.blank? || path.blank?

            audio = DataCycleCore::Audio.find_by(id: audio_id)
            return nil if audio.blank?

            audio&.metadata&.dig(*path)
          end
        end
      end
    end
  end
end
