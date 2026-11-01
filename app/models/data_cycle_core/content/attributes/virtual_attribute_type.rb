# frozen_string_literal: true

module DataCycleCore
  module Content
    module Attributes
      # Base type of the template attributes, which have no column of their own: their value lives
      # in an association or a jsonb column, and AR leaves them out of every INSERT and UPDATE.
      # A subclass only implements cast. AR still calls serialize, to compare values and when
      # changes_applied stores the saved value, so serialize answers the same normalized form.
      class VirtualAttributeType < ActiveModel::Type::Value
        # Serializes to the same comparable form as cast.
        #
        # @param value [Object] Input value.
        # @return [Object] The value as cast normalizes it.
        def serialize(value)
          cast(value)
        end

        # Returns adapter-provided values unchanged.
        #
        # @param value [Object] Raw persisted value.
        # @return [Object] Unmodified value.
        def deserialize(value)
          value
        end
      end
    end
  end
end
