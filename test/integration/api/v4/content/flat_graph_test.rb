# frozen_string_literal: true

require 'v4/base'
require 'rake_helpers/json_ld_node_renderer'

module DataCycleCore
  module Api
    module V4
      module Content
        # The flat render mode the JSON-LD export runs on (#50623). Rendered through JsonLdNodeRenderer
        # the way the export does, not over HTTP: the mode is the graph_references assign, which only
        # the export sets, and ApiBaseController answers include=full.recursive with a 400.
        class FlatGraphTest < DataCycleCore::V4::Base
          include DataCycleCore::ActiveStorageHelper

          before(:all) do
            @poi = DataCycleCore::V4::DummyDataHelper.create_data('full_poi')
            @image = @poi.image.first
            @container = DataCycleCore::TestPreparations.create_content(template_name: 'Container', data_hash: { name: 'FlatGraphContainer' })
            @part = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'FlatGraphPart' })
            @part.is_part_of = @container.id
            @part.save
            # the embedded Ergänzende Information links an image of its own, so the node's references
            # only survive a warm embedded fragment cache if that cache is bypassed in flat mode
            @embedded_host = DataCycleCore::TestPreparations.create_content(
              template_name: 'POI',
              data_hash: { name: 'FlatGraphEmbeddedHost', additional_information: [{ name: 'Embedded with a link', image: [@image.id] }] }
            )
            # Produkt#offers carries translated: true, POI#additional_information does not - the pair is
            # what tells a resolved translatable_embedded apart from a constant one
            @organization = DataCycleCore::TestPreparations.create_content(template_name: 'Organization', data_hash: { name: 'FlatGraphOrganization' })
            @product = DataCycleCore::TestPreparations.create_content(
              template_name: 'Produkt',
              data_hash: { name: 'FlatGraphProduct', offers: [{ name: 'Translated embedded offer', offered_by: [@organization.id] }] }
            )
          end

          def node_renderer(locales = ['de'])
            @node_renderers ||= {}
            @node_renderers[locales] ||= JsonLdNodeRenderer.new(locales:, logger: Logger.new(File::NULL), endpoint_id: 'flat-graph-test')
          end

          # @return [Array(Hash, Hash)] the parsed node and the references it collected
          def render_node(bucket, id, locales = ['de'])
            node = node_renderer(locales).node(bucket, id)

            [JSON.parse(node['json']), node['refs']]
          end

          # @return [Array<String>] the SQL the block issued
          def capture_queries
            queries = []
            subscription = ActiveSupport::Notifications.subscribe('sql.active_record') do |*, payload|
              queries << payload[:sql] unless payload[:name].to_s.in?(['SCHEMA', 'TRANSACTION'])
            end

            yield

            queries
          ensure
            ActiveSupport::Notifications.unsubscribe(subscription)
          end

          test 'a linked thing becomes a reference and is recorded for the worklist' do
            json, refs = render_node(:things, @poi.id)

            assert_equal [{ '@id' => @image.id }], json['image']
            assert_includes refs['things'], @image.id
          end

          test 'every concept becomes a reference and is recorded for the worklist' do
            json, refs = render_node(:things, @poi.id)

            assert_predicate json['dc:classification'], :present?
            assert_equal [['@id']], json['dc:classification'].map(&:keys).uniq
            assert_empty json['dc:classification'].pluck('@id') - refs['concepts']
            assert_empty refs['schemes']
          end

          test 'a concept references its scheme and its ancestors instead of nesting them' do
            # a concept that has a parent, or skos:broader and skos:ancestors - the only two places
            # render_classification is reached with a concept rather than a scheme - go unasserted:
            # Concept's default scope orders across every tree, so `concepts.first` need not have one
            concept = @poi.concepts.detect { |item| item.ancestors.any? }

            assert_not_nil concept, 'the fixture needs one concept with a parent'

            json, refs = render_node(:concepts, concept.id)

            assert_equal concept.id, json['@id']
            assert_equal({ '@id' => concept.concept_scheme.id }, json['skos:inScheme'])
            assert_equal [concept.concept_scheme.id], refs['schemes']
            assert_equal({ '@id' => concept.ancestors.first.id }, json['skos:broader'])
            assert_empty concept.ancestors.map(&:id) - refs['concepts']
          end

          test 'a container and its part reference each other instead of nesting' do
            json, refs = render_node(:things, @container.id)

            assert_equal [{ '@id' => @part.id }], json['hasPart']
            assert_includes refs['things'], @part.id

            part_json, part_refs = render_node(:things, @part.id)

            assert_equal({ '@id' => @container.id }, part_json['isPartOf'])
            assert_includes part_refs['things'], @container.id
          end

          test 'an embedded content becomes a reference and is recorded for the worklist' do
            embedded = @embedded_host.additional_information.first
            json, refs = render_node(:things, @embedded_host.id)

            assert_equal [{ '@id' => embedded.id }], json['dc:additionalInformation']
            assert_includes refs['things'], embedded.id
            # the image the embedded content links is reached through that node now, not through its host
            assert_not_includes refs['things'], @image.id
          end

          test 'a hoisted embedded content renders as a node of its own' do
            embedded = @embedded_host.additional_information.first
            json, refs = render_node(:things, embedded.id)

            assert_equal embedded.id, json['@id']
            assert_equal [{ '@id' => @image.id }], json['image']
            assert_includes refs['things'], @image.id
          end

          # dc:multilingual and the in_language? gate both follow the host attribute's `translated`
          # flag. A hoisted node has no host attribute, so it resolves the flag from the link that put
          # it into the @graph - see JsonLdNodeRenderer#translatable_embedded?.
          test 'a hoisted embedded content follows an untranslated host attribute' do
            embedded = @embedded_host.additional_information.first
            json, = render_node(:things, embedded.id)
            english, = render_node(:things, embedded.id, ['en'])

            assert_not json['dc:multilingual']
            # _content_details renders every property inside the in_language? gate, so a closed gate
            # leaves the header and the translations and nothing else - the image the de node carries
            assert_equal [{ '@id' => @image.id }], json['image']
            assert_nil english['image']
          end

          test 'a hoisted embedded content follows a translated host attribute' do
            offer = @product.offers.first
            json, = render_node(:things, offer.id)
            english, = render_node(:things, offer.id, ['en'])

            assert json['dc:multilingual']
            # the same gate, held open by the host attribute's flag rather than by the node's locales
            assert_equal [{ '@id' => @organization.id }], english['offeredBy']
          end

          test 'an id whose row is gone yields no node rather than raising' do
            # a wave resolves ids out of references cached for up to a year, so they outlive their rows
            assert_nil node_renderer.node(:things, SecureRandom.uuid)
            assert_nil node_renderer.node(:concepts, SecureRandom.uuid)
          end

          # What a host project enabling a `type: asset` property gets - the shipped six are all
          # api.disabled, Asset-Template-1 is not: an export that stops, rather than a document
          # pointing at an assets row no wave renders. ActionView wraps the raise; JsonLdNodeRenderer
          # retries only SystemStackError and ConnectionTimeoutError, so it fails the run.
          test 'an asset raises rather than becoming a reference no wave can resolve' do
            asset = upload_image('test_rgb.gif')
            content = DataCycleCore::TestPreparations.create_content(template_name: 'Asset-Template-1', data_hash: { 'name' => 'FlatGraphAsset', 'asset' => asset })

            error = assert_raises(ActionView::Template::Error) { node_renderer.node(:things, content.id) }

            assert_instance_of DataCycleCore::ApiRenderer::GraphReferences::UnsupportedNode, error.cause
            assert_includes error.cause.message, 'DataCycleCore::Image'
          end

          # The flat branches pluck their ids ahead of the data.present? guard, which would load the rows
          # first - ActiveRecord::Relation#blank? reads records, and pluck then reads the loaded ones.
          # The POI issued seven SELECT "things".* and no id-only query before that.
          #
          # The relation loads left over join thing_translations: an embedded property without
          # translated: true - the POI's additional_information - is one load_embedded_object
          # materialises per locale, so those rows load by design. The Produkt covers the other half of
          # that pair, offers carrying translated: true, which is what reaches _embedded.jb's pluck.
          test 'a reference reads the linked ids, not the rows behind them' do
            queries = capture_queries do
              render_node(:things, @poi.id)
              render_node(:things, @product.id)
            end
            relation_queries = queries.grep(/FROM "things" INNER JOIN "content_contents"/).grep_v(/thing_translations/)

            assert_predicate relation_queries, :present?
            assert_empty relation_queries.grep(/SELECT "things"\.\*/)
          end

          # content_content_links carries both directions of every link, so a link that merely points at
          # the embedded content matches the same query as the property it is embedded in - see
          # JsonLdNodeRenderer#embedding_property, which picks the type: embedded one. The no-op update
          # rewrites the embedding row to the end of the heap, so an unordered read hands back the text
          # link first and a pick of that first row resolves the flag off relation: linked_to_text.
          test 'a link pointing at a hoisted embedded content does not decide its host attribute' do
            offer = @product.offers.first
            DataCycleCore::ContentContent.create!(content_a_id: @organization.id, content_b_id: offer.id, relation_a: 'linked_to_text', relation_b: 'linked_in_text')
            DataCycleCore::ContentContent::Link.where(content_a_id: @product.id, content_b_id: offer.id).update_all('relation = relation')

            json, = render_node(:things, offer.id)

            assert json['dc:multilingual']
          end

          test 'nothing flattens without the collector, whatever the include list says' do
            get api_v4_thing_path(id: @poi.id, include: 'image')

            assert_response :success
            image = response.parsed_body.dig('@graph', 0, 'image', 0)

            assert_equal @image.id, image['@id']
            assert_predicate image['name'], :present?
          end
        end
      end
    end
  end
end
