# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Feature
    # #47882: who gets the stockPixie's wand, what an image is drawn from, and what accepting one
    # creates. The image model is stubbed; the endpoints are under test in
    # test/integration/feature/stock_pixie_test.rb.
    class StockPixieTest < DataCycleCore::TestCases::ActiveSupportTestCase
      PIXIE = DataCycleCore::Feature::StockPixie
      IMAGE_FILE = File.join(DataCycleCore::TestPreparations::ASSETS_PATH, 'images', 'test_rgb.jpeg')

      before(:all) do
        @user = DataCycleCore::User.find_by(email: 'admin@datacycle.at')
      end

      setup do
        # more than a name, which alone is not drawn from
        @poi = DataCycleCore::TestPreparations.create_content(template_name: 'POI', data_hash: { name: 'Hochsteinalm', description: 'Hoch über dem Tal.' })
      end

      def drawn(media_type: 'image/jpeg')
        { data: Base64.strict_encode64(File.binread(IMAGE_FILE)), media_type: }
      end

      def opted_in(configuration = {}, &)
        with_feature(PIXIE, configuration: STOCK_PIXIE_OPTED_IN.merge(configuration), &)
      end

      def preview(model = AiLectorDouble.new(answer: drawn), content: @poi, **options)
        opted_in { with_ai_lector(model) { PIXIE.preview(content, 'image', @user, locale: 'de', **options) } }
      end

      def accept(preview, content: @poi, user: @user, key: 'image', image: preview[:image], configuration: {})
        opted_in(configuration) { PIXIE.accept(content, key, user, image:, signature: preview[:signature], locale: 'de') }
      end

      def data_pixies_syncs(thing)
        thing.external_system_syncs.joins(:external_system).where(external_systems: { identifier: PIXIE::EXTERNAL_SYSTEM_IDENTIFIER })
      end

      test 'it offers an image attribute that opted in on a stored content' do
        opted_in do
          assert PIXIE.offered?(@poi, 'image', @user)
          assert_not PIXIE.offered?(@poi, 'logo', @user), 'an attribute that did not opt in'
          # the image is drawn from the stored data, which a content being created does not have
          assert_not PIXIE.offered?(DataCycleCore::Thing.new(template_name: 'POI'), 'image', @user)
          assert_not PIXIE.offered?(@poi, 'image', nil)
        end
      end

      test 'it is not offered to a user who may not have the model write the attribute' do
        opted_in do
          PIXIE.stub(:model_allowed?, false) do
            # the aiLector's right, which projects grant to few roles (data.pixies verwenden)
            assert_not PIXIE.offered?(@poi, 'image', @user)
          end
        end
      end

      test 'it is not offered to a user who may not edit the attribute or create an image' do
        opted_in do
          PIXIE.stub(:attribute_editable?, false) do
            assert_not PIXIE.offered?(@poi, 'image', @user)
          end

          # accepting creates an image content, as the object browser's "Neu" does
          @user.stub(:can?, ->(action, *) { action != :create }) do
            assert_not PIXIE.offered?(@poi, 'image', @user)
          end
        end
      end

      test 'it is not offered without an image model to ask' do
        # the ai_lector feature's own system is a language model
        opted_in('external_source' => nil) do
          assert_not PIXIE.offered?(@poi, 'image', @user)
        end
      end

      test 'it is not offered on an embedded content' do
        opted_in do
          # its data would be read from its owner, whose right it does not ask
          @poi.stub(:embedded?, true) do
            assert_not PIXIE.offered?(@poi, 'image', @user)
          end
        end
      end

      test 'only an attribute that links an image template has a wand' do
        with_feature(PIXIE, configuration: STOCK_PIXIE_OPTED_IN.merge('attribute_keys' => ['image', 'description'])) do
          assert_equal 'Bild', PIXIE.image_template(@poi, 'image').template_name
          assert_nil PIXIE.image_template(@poi, 'description')
          assert_not PIXIE.offered?(@poi, 'description', @user)
        end
      end

      test 'the model draws from the content, the configuration and the note' do
        model = AiLectorDouble.new(answer: drawn)
        configuration = STOCK_PIXIE_OPTED_IN.merge('style' => 'Aquarell', 'motif' => 'nach Saison', 'aspect_ratio' => '16:9')

        result = with_feature(PIXIE, configuration:) do
          with_ai_lector(model) { PIXIE.preview(@poi, 'image', @user, locale: 'de', note: "  Winterstimmung,\n keine Personen ") }
        end
        request = model.requests.first

        assert_equal 'Hochsteinalm', JSON.parse(request[:source])['name']
        assert_equal 'Aquarell', request[:style]
        assert_equal 'nach Saison', request[:motif]
        assert_equal '16:9', request[:aspect_ratio]
        assert_equal 'Winterstimmung, keine Personen', request[:note]
        assert result[:image].start_with?('data:image/jpeg;base64,')
        assert_predicate result[:signature], :present?
      end

      test 'a content that says nothing but its name is not drawn from' do
        model = AiLectorDouble.new(answer: drawn)
        thin = DataCycleCore::TestPreparations.create_content(template_name: 'POI', data_hash: { name: 'TEST POI' })

        assert_nil preview(model, content: thin)
        # every drawing is billed
        assert_empty model.requests
      end

      test 'a model that drew no image the editor can be shown has failed' do
        # rather than too little data, which is what an empty answer tells the editor
        [AiLectorDouble.new(answer: drawn(media_type: 'image/svg+xml')), AiLectorDouble.new(answer: nil)].each do |model|
          error = assert_raises(DataCycleCore::Generic::Common::Error::EndpointError) { preview(model) }

          assert_equal :no_image, error.status
        end
      end

      test 'accepting creates an image of the drawn file, filed under dataPixies' do
        image = accept(preview)

        assert_predicate image, :persisted?
        assert_equal 'Bild', image.template_name
        assert_equal 'Hochsteinalm', image.name
        assert_predicate image.asset&.file, :attached?
        assert_equal 'hochsteinalm.jpg', image.asset.name
        # the dashboard's filter "Externes System" with type Duplikat finds it by this
        assert_equal [DataCycleCore::ExternalSystemSync::SYNC_TYPES[:duplicate]], data_pixies_syncs(image).pluck(:sync_type)
      end

      test 'an image accepted in a language the content lacks is named in the one it has' do
        drawn_preview = preview
        image = opted_in { PIXIE.accept(@poi, 'image', @user, image: drawn_preview[:image], signature: drawn_preview[:signature], locale: 'en') }

        # the German-only POI's English form, whose title would be NO_TRANSLATION
        assert_equal 'Hochsteinalm', I18n.with_locale(:de) { image.name }
        assert_equal 'hochsteinalm.jpg', image.asset.name
      end

      test 'the external system is created once and shared by every accepted image' do
        first = accept(preview)
        second = accept(preview)

        assert_equal 1, DataCycleCore::ExternalSystem.where(identifier: PIXIE::EXTERNAL_SYSTEM_IDENTIFIER).count
        assert_equal data_pixies_syncs(first).pick(:external_system_id), data_pixies_syncs(second).pick(:external_system_id)
      end

      test 'only an image this pixie drew for this user, content and attribute is accepted' do
        drawn_preview = preview
        other_poi = DataCycleCore::TestPreparations.create_content(template_name: 'POI', data_hash: { name: 'Talstation', description: 'Am Fuß des Bergs.' })
        other_user = DataCycleCore::User.where.not(id: @user.id).first
        tampered = "data:image/jpeg;base64,#{Base64.strict_encode64('ein Foto, das keines ist')}"

        assert_no_difference -> { DataCycleCore::Thing.where(template_name: 'Bild').count } do
          # an image passed for a generated one would be marked as AI-generated without being so
          assert_nil accept(drawn_preview, image: tampered)
          assert_nil accept(drawn_preview, content: other_poi)
          assert_nil accept(drawn_preview, user: other_user)
          assert_nil accept(drawn_preview, key: 'logo')
          assert_nil accept(drawn_preview.merge(signature: 'forged'))
        end
      end

      test 'an expired preview is not accepted' do
        drawn_preview = preview

        travel(PIXIE::PREVIEW_TTL + 1.minute) do
          assert_nil accept(drawn_preview)
        end
      end

      test 'the defaults are written, one for an attribute the template lacks is left out' do
        image = accept(preview, configuration: { 'defaults' => { 'caption' => 'Symbolbild', 'not_an_attribute' => 'x' } })

        assert_predicate image, :persisted?
        assert_equal 'Symbolbild', image.caption
      end

      test 'an image template with contributors links the stockPixie as an AI agent' do
        template = DataCycleCore::ThingTemplate.cached_by_template_name('StockPixie-Image').template_thing

        image = PIXIE.stub(:image_template, template) { accept(preview) }
        agent = image.contributor.first
        generated = DataCycleCore::Concept.for_tree(DataCycleCore::AiAgentService::CONCEPT_SCHEME).find_by(external_key: 'odta:AIGenerated')

        assert_equal DataCycleCore::AiAgentService::TEMPLATE_NAME, agent.template_name
        assert_equal 'stockPixie', agent.name
        # the image itself is generated, unlike a generated ALT text
        assert_equal [generated.id], agent.get_data_hash[DataCycleCore::AiAgentService::DEGREE_PROPERTY]
      end

      test 'a rejected image content leaves no file behind' do
        drawn_preview = preview

        assert_no_difference [-> { DataCycleCore::Asset.count }, -> { ActiveStorage::Blob.count }] do
          # The file goes with the asset's purge job, the thumbnail Image#set_duplicate_hash made with
          # the one that job enqueues for its variant record, so the jobs run as they are enqueued.
          perform_enqueued_jobs do
            DataCycleCore::DataHashService.stub(:create_internal_object, ->(*) { DataCycleCore::Thing.new(template_name: 'Bild') }) do
              assert_raises(ActiveRecord::RecordInvalid) { accept(drawn_preview) }
            end
          end
        end
      end

      test 'an aspect ratio that is not one is left to the model' do
        model = AiLectorDouble.new(answer: drawn)

        # an unquoted :aspect_ratio: 16:9, which YAML reads as the base-60 integer 58140
        with_feature(PIXIE, configuration: STOCK_PIXIE_OPTED_IN.merge('aspect_ratio' => 58_140)) do
          with_ai_lector(model) { PIXIE.preview(@poi, 'image', @user, locale: 'de') }
        end

        assert_nil model.requests.first[:aspect_ratio]
      end

      test 'an image template without contributors is logged, as its images get no AI agent' do
        logged = []

        # the test app's Bild has no contributor, unlike a project's with the ai_involvement mixin
        image = Rails.logger.stub(:warn, ->(message = nil, &) { logged << message.to_s }) { accept(preview) }

        assert_predicate image, :persisted?
        assert(logged.any? { |message| message.include?('Bild has no contributor') })
      end
    end
  end
end
