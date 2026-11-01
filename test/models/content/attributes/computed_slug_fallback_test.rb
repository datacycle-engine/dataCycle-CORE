# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Content
    module Attributes
      # [#51679] An aggregate template's slug is computed from its linked contents
      # (AggregateTemplate#slug_definition), which leaves it blank where none of them has one in the
      # locale. The compute then falls back to DefaultValue::Slug.generate_slug, made unique like a
      # linked slug: a second aggregate with the same title would otherwise raise RecordNotUnique on
      # index_thing_translations_on_slug_include_thing_id.
      class ComputedSlugFallbackTest < DataCycleCore::TestCases::ActiveSupportTestCase
        TEMPLATE_NAME = 'Aggregate-Slug-Article'

        before(:all) do
          schema = DataCycleCore::ThingTemplate.find_by!(template_name: 'Artikel').schema.deep_dup
          schema['name'] = TEMPLATE_NAME
          schema['properties']['aggregate_for'] = { 'label' => 'aggregate_for', 'type' => 'linked', 'template_name' => 'Artikel' }
          schema['properties'].merge!(
            DataCycleCore::MasterData::Templates::AggregateTemplate.new(data: {})
              .send(:slug_definition, key: 'slug', prop: schema['properties']['slug'])
              .to_h { |key, prop| [key, prop.to_hash] }
          )

          DataCycleCore::ThingTemplate.upsert({ template_name: TEMPLATE_NAME, schema:, updated_at: Time.zone.now }, unique_by: :template_name)
          DataCycleCore::ThingTemplate.reset_template_caches!
        end

        test 'an aggregate slug no linked content provides falls back to the title, made unique' do
          first = create_content(TEMPLATE_NAME, { 'name' => 'Gleicher Name' })
          second = create_content(TEMPLATE_NAME, { 'name' => 'gleicher name' })

          assert_equal('gleicher-name', first.slug)
          assert_equal('gleicher-name-1', second.slug)
        end
      end
    end
  end
end
