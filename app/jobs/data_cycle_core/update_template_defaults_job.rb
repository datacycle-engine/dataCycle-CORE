# frozen_string_literal: true

module DataCycleCore
  class UpdateTemplateDefaultsJob < UniqueApplicationJob
    queue_as :cache_invalidation
    queue_with_priority 5
    limits_concurrency key: ->(*args) { args[0] }

    def perform(id)
      DataCycleCore::Thing.find(id).set_template_default_values
    end
  end
end
