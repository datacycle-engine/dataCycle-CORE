# frozen_string_literal: true

module DataCycleCore
  # Runs a test class against the transitive collected_concept_contents generator: enables
  # Feature::TransitiveClassificationPath, switches the triggers over and rebuilds the path tables
  # before the class's own before(:all). After its after(:all) only the flag goes back: the triggers
  # and tables roll back with the class's transaction (MinitestHookHelper's around(:all)), while the
  # flag is process state that not every later test class resets.
  #
  # Plain before_all/after_all rather than before(:all) in an `included` block: minitest-hooks
  # defines those as methods on the class, so a class's own before(:all) would replace this one
  # instead of reaching it through super.
  module TransitiveClassificationPathTestHelper
    def before_all
      super
      @transitive_classification_path_was_enabled = DataCycleCore.features[:transitive_classification_path][:enabled]
      enable_transitive_classification_path(true)
      DataCycleCore::Feature::TransitiveClassificationPath.update_triggers(false)
      DataCycleCore::Feature::TransitiveClassificationPath.rebuild_transitive_tables!
    end

    def after_all
      enable_transitive_classification_path(@transitive_classification_path_was_enabled)
      super
    end

    private

    def enable_transitive_classification_path(enabled)
      DataCycleCore.features[:transitive_classification_path][:enabled] = enabled
      DataCycleCore::Feature::TransitiveClassificationPath.reload
    end
  end
end
