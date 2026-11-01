# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ThingTemplateTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @template = DataCycleCore::ThingTemplate.find_by(template_name: 'Artikel') || DataCycleCore::ThingTemplate.first
    end

    test 'thing templates are readonly' do
      assert_predicate(@template, :readonly?)
    end

    test 'computed_property_names returns distinct, sorted, top-level computed attributes' do
      names = DataCycleCore::ThingTemplate.computed_property_names

      assert_kind_of(Array, names)
      assert_equal(names.uniq, names)
      assert_equal(names.sort, names)
      assert(names.none? { |name| name.include?('.') }, 'expected only top-level (non-nested) property names')
    end

    test 'scopes build valid relations' do
      assert_kind_of(Array, DataCycleCore::ThingTemplate.with_default_data_type(['Artikel']).to_a)
      assert_kind_of(Array, DataCycleCore::ThingTemplate.without_default_data_type(['Artikel']).to_a)
      assert_kind_of(Array, DataCycleCore::ThingTemplate.with_schema_type('schema:Article').to_a)
      assert_kind_of(Array, DataCycleCore::ThingTemplate.without_schema_type('schema:Article').to_a)
      assert_kind_of(Array, DataCycleCore::ThingTemplate.with_schema_classification_paths(['Inhaltstypen']).to_a)
      assert_kind_of(Array, DataCycleCore::ThingTemplate.without_schema_classification_paths(['Inhaltstypen']).to_a)
      assert_kind_of(Array, DataCycleCore::ThingTemplate.with_content_classification_paths(['Inhaltstypen']).to_a)
      assert_kind_of(Array, DataCycleCore::ThingTemplate.without_content_classification_paths(['Inhaltstypen']).to_a)
    end

    test 'schema_sorted orders properties by sorting' do
      sorted = @template.schema_sorted

      assert(sorted.key?('properties'))
      assert_equal(@template.property_names.sort, sorted['properties'].keys.sort)
    end

    test 'all_templates indexes every template and sets thing counts' do
      all = @template.all_templates

      assert_kind_of(Hash, all)
      assert(all.key?(@template.template_name))
      assert_kind_of(Integer, all[@template.template_name].thing_count)
    end

    test 'thing_count returns the number of things for the template' do
      assert_kind_of(Integer, @template.thing_count)
    end

    test 'schema_as_json builds an annotated schema' do
      content = @template.schema_as_json

      assert(content.key?('properties'))
      assert(content.key?('api_schema_types'))
      assert(content.key?('thing_count'))
      @template.property_names.each do |property_name|
        assert(content['properties'][property_name].key?('api_name'))
      end
    end

    test 'class-level schema_as_json maps every template' do
      result = DataCycleCore::ThingTemplate.schema_as_json

      assert_kind_of(Array, result)
      assert_equal(DataCycleCore::ThingTemplate.count, result.size)
      assert(result.all? { |tt| tt.key?('properties') })
    end

    test 'schema_as_json marks already-visited embedded templates as recursive' do
      embedded_name = @template.template_thing.embedded_property_names.first

      assert_predicate(embedded_name, :present?, 'expected the test template to have an embedded property')

      embedded_templates = Array.wrap(@template.schema_sorted.dig('properties', embedded_name, 'template_name'))
      content = @template.schema_as_json(Set.new(embedded_templates))

      assert(content['properties'][embedded_name]['embedded_schema'].any? { |e| e['recursive'] })
    end

    # Api::Config::SchemaController#index renders every template in one response, so a single
    # template naming one that has no thing_templates row - a data definition removed while a
    # template row it embeds stays behind - used to take the whole endpoint down with a NoMethodError.
    #
    # The reference is made genuinely dangling rather than stubbed away: #all_templates seeds the map
    # it returns into every template in it, so hiding a row from one instance leaves the full
    # catalogue in place from the first level of recursion down - which is where a real dangling
    # reference sits, one template below the one being rendered.
    test 'schema_as_json marks an embedded template with no thing_templates row as missing' do
      create_dangling_template('DcDanglingParent', 'DcMissingTarget')

      content = DataCycleCore::ThingTemplate.find_by(template_name: 'DcDanglingParent').schema_as_json

      assert_equal([{ 'name' => 'DcMissingTarget', 'missing' => true }], content['properties']['child']['embedded_schema'])
    end

    test 'a dangling reference one level down does not take the response with it' do
      create_dangling_template('DcDanglingParent', 'DcMissingTarget')
      create_dangling_template('DcDanglingGrandparent', 'DcDanglingParent')

      content = DataCycleCore::ThingTemplate.find_by(template_name: 'DcDanglingGrandparent').schema_as_json

      assert_includes(missing_references(content), 'DcMissingTarget')
    end

    # The endpoint's own shape: every template in one response, one of them dangling.
    test 'class-level schema_as_json survives a dangling reference' do
      create_dangling_template('DcDanglingParent', 'DcMissingTarget')

      rendered = DataCycleCore::ThingTemplate.all.schema_as_json

      assert_kind_of(Array, rendered)
      assert_includes(missing_references(rendered), 'DcMissingTarget')
    end

    # A narrowing scope must not turn every embedded reference into a missing one: schema_as_json is
    # reached from a relation through Relation#scoping, so all_templates resolves unscoped.
    test 'a scoped relation still resolves embedded references' do
      referenced = DataCycleCore::ThingTemplate.where.not(template_name: @template.template_name)
        .find { |t| t.template_thing.embedded_property_names.any? }

      skip('no embedded property outside the test template') if referenced.blank?

      rendered = DataCycleCore::ThingTemplate.where(template_name: referenced.template_name).schema_as_json

      assert_empty(missing_references(rendered), 'a narrowing scope must not make live references look dangling')
    end

    test 'a template cannot be deleted while a content of it remains' do
      content = create_content('Artikel', { name: 'Template Delete Restricted' })

      assert_raises(ActiveRecord::InvalidForeignKey) do
        ActiveRecord::Base.transaction(requires_new: true) do
          DataCycleCore::ThingTemplate.where(template_name: content.template_name).delete_all
        end
      end
      assert DataCycleCore::Thing.exists?(content.id)
    end

    test 'schema_types and schema_ancestors return arrays' do
      assert_kind_of(Array, @template.schema_types)
      assert_kind_of(Array, @template.schema_ancestors)
    end

    test 'schema_types appends the dcls: leaf even when the template is named like its last schema.org ancestor' do
      template = DataCycleCore::ThingTemplate.find_by(template_name: 'Organization')

      assert_equal([['Organization', 'dcls:Organization']], template.schema_types)
    end

    test 'class-level things returns the things of the scoped templates' do
      assert_kind_of(Integer, DataCycleCore::ThingTemplate.where(template_name: @template.template_name).things.count)
    end

    test 'translated_property_labels returns labelled keys for array attributes' do
      assert_empty(DataCycleCore::ThingTemplate.translated_property_labels(locale: :de, attributes: []))

      labels = DataCycleCore::ThingTemplate.translated_property_labels(locale: :de, attributes: ['name'])

      assert_kind_of(Array, labels)
    end

    test 'translated_property_labels resolves hash attributes scoped by template' do
      labels = DataCycleCore::ThingTemplate.translated_property_labels(
        locale: :de,
        attributes: { 'name' => [@template.template_name] }
      )

      assert_kind_of(Array, labels)
    end

    private

    # A template row whose embedded property names a template that has no row of its own.
    #
    # @param template_name [String]
    # @param embeds [String] the name with no thing_templates row behind it
    def create_dangling_template(template_name, embeds)
      DataCycleCore::ThingTemplate.upsert_all([{
        template_name:,
        content_type: 'embedded',
        boost: 1,
        schema: {
          'name' => template_name, 'type' => 'object', 'content_type' => 'embedded',
          'properties' => {
            'id' => { 'type' => 'key', 'label' => 'id' },
            'child' => { 'type' => 'embedded', 'label' => embeds, 'template_name' => embeds }
          }
        }
      }], unique_by: :template_name)
      DataCycleCore::ThingTemplate.reset_template_caches!
    end

    # @param node [Object] any part of a schema_as_json result
    # @return [Array<String>] the name of every reference reported as missing, at any depth
    def missing_references(node, found = [])
      case node
      when ::Hash
        found << node['name'] if node['missing'] && node['name'].present?
        node.each_value { |value| missing_references(value, found) }
      when ::Array
        node.each { |value| missing_references(value, found) }
      end

      found
    end
  end
end
