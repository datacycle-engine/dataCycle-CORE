# frozen_string_literal: true

module DataCycleCore
  module Utility
    module Compute
      module Slug
        extend Extensions::ValueByPathExtension

        class << self
          # The first linked content's slug, or where none of them has one in the locale, the slug
          # Utility::DefaultValue::Slug.generate_slug derives from the content itself. Both are made
          # unique here, since a save's Content::Extensions::Slug#transform_slugs runs before the computes.
          #
          # @return [String] the unique slug
          def slug_value_from_first_existing_linked(computed_parameters:, computed_definition:, content:, key:, data_hash: {}, **args)
            value = Common.attribute_value_from_first_existing_linked(computed_parameters:, computed_definition:, content:, key:, **args)
            value = Utility::DefaultValue::Slug.generate_slug(content:, data_hash:) if value.blank?

            content.slugify(value)
          end
        end
      end
    end
  end
end
