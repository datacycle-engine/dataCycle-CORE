# frozen_string_literal: true

module DataCycleCore
  module Feature
    # Test stand-in for the ai_lector backend feature (plugin gem datacycle-feature-ai_lector), which
    # is not loaded in data-cycle-core's standalone test environment. See ContentClassifier for why
    # the stand-in has to be a boot-time constant rather than a definition inside a test file.
    #
    # Only the surface the descriptionPixie and the stockPixie call is declared: .new with the gem's
    # keywords, #get_description and #get_stock_image, which answer nil rather than reaching for a
    # network; a test stubs what its case needs. .config_by_type answers no tips or improvements, so
    # the aiLector's dropdown renders with nothing but the text pixies in it. Like the gem it is held
    # to #enabled? alone, because its own :allowed: is decided per attribute for that dropdown and
    # says nothing about a dependent pixie.
    class AiLector < Base
      class << self
        # @return [Symbol] see Feature::Base.dependency_check
        def dependency_check
          :enabled
        end

        # @return [Hash] the tips or improvements configured for an attribute: none here
        def config_by_type(*)
          {}
        end
      end

      # @param _options [Hash] what the gem takes: locale, current_user, external_source
      def initialize(**_options)
        super(content: nil)
      end

      # @return [String, nil] the generated text
      def get_description(**)
        nil
      end

      # @return [Hash, nil] { data: <base64>, media_type: } of the drawn image
      def get_stock_image(**)
        nil
      end
    end
  end
end
