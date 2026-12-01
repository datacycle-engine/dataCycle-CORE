# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ConceptTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @es_id = ExternalSystem.first.id
      @ca = Concept.create(name: SecureRandom.hex(10), description: SecureRandom.hex(20), external_system_id: @es_id)
    end

    test 'create new concept' do
      concept_scheme1 = ConceptScheme.create!(name: 'test')
      concept1 = Concept.create(name: 'test', external_system_id: @es_id, internal: true, concept_scheme: concept_scheme1)

      assert concept1.is_a?(Concept)
      assert_equal 'test', concept1.name
      assert_equal @es_id, concept1.external_system_id
      assert concept1.internal
      assert_equal concept_scheme1.id, concept1.concept_scheme.id
    end

    test 'create new concept with parent' do
      concept_scheme1 = ConceptScheme.create!(name: 'test')
      concept1 = Concept.create(name: 'test', external_system_id: @es_id, internal: true, concept_scheme: concept_scheme1, parent: @ca)

      assert concept1.is_a?(Concept)
      assert_equal 'test', concept1.name
      assert_equal @es_id, concept1.external_system_id
      assert concept1.internal
      assert_equal concept_scheme1.id, concept1.concept_scheme.id
      assert_equal @ca.id, concept1.parent.id
    end

    test 'create accepts an array of attribute hashes' do
      concept_scheme1 = ConceptScheme.create!(name: SecureRandom.hex(8))
      concepts = Concept.create([
                                  { name: 'arr1', external_system_id: @es_id, concept_scheme: concept_scheme1 },
                                  { name: 'arr2', external_system_id: @es_id, concept_scheme: concept_scheme1 }
                                ])

      assert_equal(2, concepts.size)
      assert(concepts.all?(Concept))
    end

    test 'create! creates a concept and accepts arrays' do
      concept_scheme1 = ConceptScheme.create!(name: SecureRandom.hex(8))
      concept = Concept.create!(name: 'bang', external_system_id: @es_id, internal: true, concept_scheme: concept_scheme1)

      assert(concept.is_a?(Concept))
      assert_equal('bang', concept.name)

      concepts = Concept.create!([{ name: 'bang_arr', external_system_id: @es_id, concept_scheme: concept_scheme1 }])

      assert_equal(1, concepts.size)
    end

    test 'order_by_similarity builds a similarity-ordered relation' do
      assert_nothing_raised { Concept.order_by_similarity('tag').limit(1).to_a }
    end

    test 'ancestors returns the ancestor concepts of a tree concept' do
      tag_concept = Concept.for_tree('Tags').first

      assert_predicate tag_concept.concept_path, :present?
      assert_kind_of(Array, tag_concept.ancestors.to_a)
    end

    test 'to_api_default_values and to_hash expose identity attributes' do
      concept = @ca

      assert_equal(concept.id, concept.to_api_default_values['@id'])
      assert_equal('skos:Concept', concept.to_api_default_values['@type'])
      assert_equal('DataCycleCore::Concept', concept.to_hash['class_type'])
    end

    test 'color and color? read the ui_configs color' do
      concept = @ca

      assert_nil concept.color
      assert_not concept.color?
    end

    test 'icon returns nil without a configured icon and the asset url with one' do
      concept = @ca

      assert_nil concept.icon
      assert_not concept.icon?

      view_helpers = Class.new { def dc_image_url(path) = "/assets/#{path}" }.new

      DataCycleCore.stub(:classification_icons, { concept.id => 'star.svg' }) do
        DataCycleCore::LocalizationService.stub(:view_helpers, view_helpers) do
          assert_equal('/assets/icons/star.svg', concept.icon)
        end
      end
    end

    test 'to_sync_data serializes a concept and the class scope maps over many' do
      assert_not_nil @ca.to_sync_data
      assert_kind_of(Array, Concept.for_tree('Tags').to_sync_data)
    end

    test 'parent_id and external_system_identifier delegate to associations' do
      assert_nil @ca.parent_id
      assert_equal(ExternalSystem.find(@es_id).identifier, @ca.external_system_identifier)
    end

    test 'validate_color_format rejects non-hex colors' do
      concept = @ca
      concept.ui_configs = { 'color' => 'not-a-hex' }
      concept.valid?

      assert(concept.errors.added?(:ui_configs, :color_format))
    end

    test 'set_internal_name derives the internal name from the changed name' do
      concept = @ca
      concept.name = 'changed concept name'
      concept.valid?

      assert_equal('changed concept name', concept.internal_name)
    end

    test 'save stores the description sanitized in every locale' do
      concept = Concept.create!(name: SecureRandom.hex(10), concept_scheme: ConceptScheme.create!(name: SecureRandom.hex(8)))
      I18n.with_locale(:de) { concept.description = '<p>Tal</p><img src="x" onerror="alert(1)">&lt;img src=x onerror=alert(2)&gt;' }
      I18n.with_locale(:en) { concept.description = '<b>Valley</b><iframe src="https://example.com/track"></iframe>' }
      concept.save!

      assert_equal({ 'de' => '<p>Tal</p>&lt;img src=x onerror=alert(2)&gt;', 'en' => '<b>Valley</b>' }, concept.reload.description_i18n)
    end

    test 'save sanitizes a description stored before even when only the name changes' do
      concept = Concept.create!(name: SecureRandom.hex(10), concept_scheme: ConceptScheme.create!(name: SecureRandom.hex(8)))
      concept.update_column(:description_i18n, { 'de' => '<p>Tal</p><img src="x" onerror="alert(1)">' })
      concept.update!(name: SecureRandom.hex(10))

      assert_equal({ 'de' => '<p>Tal</p>' }, concept.reload.description_i18n)
    end

    test 'save leaves a blank description as it is' do
      concept = Concept.create!(name: SecureRandom.hex(10), concept_scheme: ConceptScheme.create!(name: SecureRandom.hex(8)))
      concept.update_column(:description_i18n, { 'de' => '', 'en' => '<b>Valley</b>' })
      concept.update!(name: SecureRandom.hex(10))

      assert_not concept.saved_change_to_description_i18n?
      assert_equal({ 'de' => '', 'en' => '<b>Valley</b>' }, concept.reload.description_i18n)
    end

    test 'assigned_things are the contents of the concept and of the concepts it maps' do
      scheme = ConceptScheme.create!(name: "Assigned Things #{SecureRandom.hex(4)}")
      concept = scheme.create_concept('A')
      mapped = scheme.create_concept('B')
      child = scheme.create_concept('A', 'C')
      create_mapping(concept, mapped)
      own = create_content('POI', { name: "Assigned Own #{SecureRandom.hex(4)}", universal_classifications: [concept.id] })
      through_mapping = create_content('POI', { name: "Assigned Mapped #{SecureRandom.hex(4)}", universal_classifications: [mapped.id] })
      create_content('POI', { name: "Assigned Child #{SecureRandom.hex(4)}", universal_classifications: [child.id] })

      assert_equal [own.id, through_mapping.id].sort, concept.assigned_things.pluck(:id).sort
      assert_not child.assigned_things.exists?(id: [own.id, through_mapping.id])
    end
  end
end
