# frozen_string_literal: true

module DataCycleCore
  module Abilities
    module Segments
      # Grants the object browser only while the user holds a valid link that lets them edit.
      class ObjectBrowserByWritableDataLinks < Base
        attr_reader :subject

        def initialize
          @subject = :object_browser
        end

        # :nodoc:
        def include?(*_args)
          user.valid_received_writable_data_links.any?
        end

        # :nodoc:
        def to_proc
          ->(*args) { include?(*args) }
        end
      end
    end
  end
end
