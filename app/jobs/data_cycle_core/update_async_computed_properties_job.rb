# frozen_string_literal: true

module DataCycleCore
  # [#51679] Its concurrency key is the content alone, so Solid Queue runs one job of a content at a
  # time and holds the others back without taking a worker thread. Two jobs of one content with
  # different keys or locales, such as both locales of a multi-locale create, would otherwise run
  # side by side: one could read a parameter the other is still computing, and since a save writes
  # back the whole metadata column its job loaded, drop the untranslated values the other stored.
  #
  # Not a UniqueApplicationJob, which dedups by the concurrency key and so would drop a third job of
  # the content, whatever its keys or locale, while two are outstanding.
  #
  # A job that waits longer than default_concurrency_control_period for a worker loses its lock: the
  # dispatcher releases the next job of its content, which another cache_invalidation thread can run
  # beside it. A semaphore has no owner, so the first job's release then lets a third run beside the
  # second, and so on down the content's backlog.
  class UpdateAsyncComputedPropertiesJob < ApplicationJob
    queue_as :cache_invalidation
    queue_with_priority 10
    limits_concurrency key: ->(id, *) { id }

    def perform(id, keys, locale = nil)
      return if keys.blank?

      content = DataCycleCore::Thing.find(id)
      computed_keys = keys.intersection(content.async_computed_property_names)
      return if computed_keys.blank?

      content.update_computed_values_for_locale(keys: computed_keys, locale:)
    end
  end
end
