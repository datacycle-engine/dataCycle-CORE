# frozen_string_literal: true

module DataCycleCore
  module MasterData
    module ImportExternalSystems
      # Reorders import and download steps by their `position:`, before or after another step.
      module StepPositions
        def sort_steps_by_position!(steps)
          sortable_steps = steps.select { |_, step| step.is_a?(Hash) && step.key?('position') }

          return steps if sortable_steps.blank?

          ordered_steps = steps.to_a

          sort_by_position_dependency(sortable_steps).each do |key|
            position = sortable_steps[key]['position']
            next unless position.is_a?(Hash)

            # Resolve the insertion anchor first, WITHOUT mutating the list, so a position
            # that cannot be resolved (neither after/before, or one referencing a missing
            # step) leaves the step in its declared order instead of silently dropping it.
            other_keys = ordered_steps.map { |(step_key, _)| step_key } - [key]

            if position.key?('after')
              after_key = position['after']&.to_s
              next unless other_keys.include?(after_key)
            elsif position.key?('before')
              before_key = position['before']&.to_s
              next unless other_keys.include?(before_key)
            else
              next
            end

            step_to_sort = ordered_steps.select { |(step_key, _)| step_key == key }
            ordered_steps.reject! { |(step_key, _)| step_key == key }

            new_index = if position.key?('after')
                          ordered_steps.rindex { |(step_key, _)| step_key == after_key } + 1
                        else
                          ordered_steps.index { |(step_key, _)| step_key == before_key }
                        end

            ordered_steps.insert(new_index, *step_to_sort)
          end

          steps.replace(ordered_steps.to_h)
          steps
        end

        def sort_by_position_dependency(sortable_steps)
          sorted = []
          visited = {}

          visit = lambda do |key|
            return if visited[key]

            visited[key] = true
            position = sortable_steps.dig(key, 'position') || {}
            after_key = position['after']&.to_s
            before_key = position['before']&.to_s

            if position.key?('after')
              visit.call(after_key) if sortable_steps.key?(after_key)
            elsif position.key?('before')
              visit.call(before_key) if sortable_steps.key?(before_key)
            end

            sorted << key
          end

          sortable_steps.each_key { |key| visit.call(key) }

          sorted
        end
      end
    end
  end
end
