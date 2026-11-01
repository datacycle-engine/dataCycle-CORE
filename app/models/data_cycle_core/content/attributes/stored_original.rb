# frozen_string_literal: true

module DataCycleCore
  module Content
    module Attributes
      # Gives a template attribute its stored value as the original. The attribute has no column,
      # so AR never reads that value itself, and *_changed?, *_was and restore_*! would compare
      # an assignment against nil instead.
      module StoredOriginal
        private

        # Seeds +attr_name+ with its stored value as the original, unless a change is pending.
        #
        # @param attr_name [String, Symbol] Attribute name.
        # @yieldreturn [Object] The stored value.
        # @return [void]
        def seed_original(attr_name)
          return if attribute_changed?(attr_name)

          self[attr_name] = yield
          clear_attribute_change(attr_name)
        end
      end
    end
  end
end
