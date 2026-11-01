# frozen_string_literal: true

require 'test_helper'
require 'v4/helpers/dummy_data_helper'
require 'rake_helpers/json_ld_export_helper'

module DataCycleCore
  # The flat JSON-LD export (#50623): the endpoint's things plus, hoisted to the top level, everything
  # they reference. Exercises ::JsonLdExportHelper, which the dc:export:export_endpoint_jsonld task
  # only invokes.
  class JsonLdExportHelperTest < DataCycleCore::TestCases::ActiveSupportTestCase
    FOLDER = 'flat_export_test'

    before(:all) do
      DataCycleCore::Thing.delete_all
      @poi = DataCycleCore::V4::DummyDataHelper.create_data('full_poi')
      @image = @poi.image.first
      @endpoint = DataCycleCore::StoredFilter.create(
        name: 'flat export endpoint',
        user_id: DataCycleCore::User.find_by(email: 'tester@datacycle.at').id,
        language: ['de'],
        parameters: [{
          'c' => 'd', 'm' => 'i', 'n' => 'Inhaltstypen', 't' => 'concept_ids',
          'v' => DataCycleCore::Concept.for_tree('Inhaltstypen').with_name('POI').pluck(:id)
        }],
        api: true
      )
    end

    def teardown
      FileUtils.rm_rf(Rails.public_path.join('uploads', 'export', FOLDER))
      super
    end

    def export(locales = 'de')
      path = ::JsonLdExportHelper.export_endpoint(endpoint_id_or_slug: @endpoint.id, locales:, folder_path: FOLDER)

      [path, JSON.parse(File.read(path))]
    end

    # Every { "@id" => ... } that stands alone is a reference to a node that has to be in the document.
    def referenced_ids(node)
      case node
      when Hash then node.keys == ['@id'] ? [node['@id']] : node.values.flat_map { |value| referenced_ids(value) }
      when Array then node.flat_map { |value| referenced_ids(value) }
      else []
      end
    end

    # The render the flat one replaced: JsonLdNodeRenderer's own assigns, minus the collector that
    # switches FlatGraphHelper into reference mode. Subclassed rather than copied, so the two renders
    # cannot drift apart as the assigns change.
    class NestedNodeRenderer < ::JsonLdNodeRenderer
      private

      def assigns(references) = super.except(:graph_references)
    end

    def nested_render(content)
      JSON.parse(NestedNodeRenderer.new(locales: ['de'], logger: Logger.new(File::NULL), endpoint_id: FOLDER).node(:things, content.id)['json'])
    end

    # Each place the nested render wrote out a content the flat document hoisted, with that
    # occurrence's own hoisted children put back to { "@id" => ... } - which is what the flat node
    # for it has to look like.
    #
    # @return [Array<Array(String, Hash)>] one [id, occurrence] pair per occurrence
    def nested_occurrences(node, graph_ids, found = [])
      case node
      when Hash
        node.each_value { |value| nested_occurrences(value, graph_ids, found) }
        found << [node['@id'], node.transform_values { |value| as_references(value, graph_ids) }] if graph_ids.include?(node['@id'])
      when Array then node.each { |value| nested_occurrences(value, graph_ids, found) }
      end

      found
    end

    def as_references(value, graph_ids)
      case value
      when Hash then graph_ids.include?(value['@id']) ? { '@id' => value['@id'] } : value.transform_values { |item| as_references(item, graph_ids) }
      when Array then value.map { |item| as_references(item, graph_ids) }
      else value
      end
    end

    test 'meta counts the endpoint result set, not the nodes the graph carries' do
      _path, document = export

      assert_equal 1, document['meta']['total']
      assert_operator document['@graph'].size, :>, document['meta']['total']
    end

    test 'a linked thing outside the endpoint is hoisted into the graph' do
      _path, document = export
      graph_ids = document['@graph'].pluck('@id')

      assert_includes graph_ids, @poi.id
      assert_includes graph_ids, @image.id
      assert_equal [{ '@id' => @image.id }], document['@graph'].find { |node| node['@id'] == @poi.id }['image']
    end

    test 'every node stands in the graph exactly once' do
      _path, document = export
      graph_ids = document['@graph'].pluck('@id')

      assert_equal graph_ids.uniq, graph_ids
    end

    test 'nothing the document references is missing from the graph' do
      _path, document = export
      graph_ids = document['@graph'].pluck('@id').to_set

      assert_empty referenced_ids(document['@graph']).to_set - graph_ids
    end

    test 'concepts and their schemes reach the graph through their referencing node' do
      _path, document = export
      scheme = @poi.concepts.first.concept_scheme
      graph_ids = document['@graph'].pluck('@id')

      assert_includes graph_ids, @poi.concepts.first.id
      assert_includes graph_ids, scheme.id
      assert_equal 'skos:ConceptScheme', document['@graph'].find { |node| node['@id'] == scheme.id }['@type']
    end

    test 'a rerun off the render cache writes the same document' do
      path, document = export
      FileUtils.rm_f("#{path}.fingerprint") # the fingerprint would skip the run outright

      _rerun_path, rerun = export

      assert_equal document['@graph'], rerun['@graph']
    end

    test 'an unchanged endpoint is skipped instead of rebuilt' do
      path, = export
      written_at = File.mtime(path)

      export

      assert_equal written_at, File.mtime(path)
    end

    # The criterion the ticket's Edge Cases list two known exceptions to: a cycle no longer cuts a
    # content short, and an opening hours description renders from its own properties now. Neither is
    # in this fixture, so every statement has to match outright.
    test 'every statement the nested render makes survives in the flat document' do
      _path, document = export
      nodes = document['@graph'].index_by { |node| node['@id'] }
      graph_ids = nodes.keys.to_set

      occurrences = nested_occurrences(nested_render(@poi), graph_ids)

      assert_operator occurrences.size, :>, 1, 'the nested render has to nest something to compare'

      documented_difference = @poi.opening_hours_description.map(&:id)

      occurrences.each do |id, occurrence|
        next if id.in?(documented_difference)

        occurrence.each { |key, value| assert_equal value, nodes[id][key], "#{id} / #{key}" }
      end
    end

    # The exception to the criterion above, and the one shape the ticket did not anticipate:
    # _embedded_opening_hours_description.jb hand-built an object with validFrom and validThrough
    # derived from the content's validity_schedule. Standing on its own, the content renders from its
    # own properties like any other node, so those two keys are gone and the schedule is there in its
    # own form.
    test 'an opening hours description trades the hand-built shape for its own properties' do
      _path, document = export
      description = @poi.opening_hours_description.first
      node = document['@graph'].find { |item| item['@id'] == description.id }

      assert_not_nil node
      assert_nil node['validFrom']
      assert_nil node['validThrough']
    end

    # Second locale, second shape: a hoisted node renders its translatable properties the way every
    # other node does, and for more than one language that is the language-tagged form. The hand-built
    # object read the value in the content's own locale and wrote the plain string. RCE exports de|en.
    test 'a hoisted opening hours description carries a language-tagged description under two locales' do
      _path, document = export('de|en')
      description = @poi.opening_hours_description.first
      node = document['@graph'].find { |item| item['@id'] == description.id }

      assert_equal [['@language', '@value']], node['description'].map(&:keys).uniq
    end

    test 'an unknown endpoint is named as such' do
      assert_raises(::JsonLdExportHelper::EndpointNotFound) do
        ::JsonLdExportHelper.export_endpoint(endpoint_id_or_slug: 'no-such-endpoint', folder_path: FOLDER)
      end
    end
  end
end
