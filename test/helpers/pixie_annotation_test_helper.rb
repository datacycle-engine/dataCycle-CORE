# frozen_string_literal: true

module DataCycleCore
  # Shared doubles of the pixie tests (#47879, #47881, #47878, #47882). They stand in for the backend
  # a pixie asks, the annotation service or the ai_lector model: what is under test is the request an
  # endpoint builds and the guards it applies, never the service.
  module PixieAnnotationTestHelper
    # the real client is an XHR: without it a CanCan denial answers with an html redirect
    JSON_HEADERS = { 'ACCEPT' => 'application/json' }.freeze
    # the features #with_pixies_disabled turns off
    PIXIES = ['annotation_pixie', 'image_description_pixie', 'classification_pixie', 'description_pixie', 'stock_pixie'].freeze
    # the definition of an attribute a text pixie writes into through a rich text editor
    RICH_TEXT = { 'type' => 'string', 'ui' => { 'edit' => { 'type' => 'text_editor' } } }.freeze
    # the stockPixie on a POI's images, asked through an image model's system, without which there
    # is no wand
    STOCK_PIXIE_OPTED_IN = { 'attribute_keys' => ['image'], 'external_source' => 'OpenRouter Image' }.freeze

    # Stands in for the ai_lector backend the descriptionPixie, the stockPixie and both image pixies
    # ask (Feature['AiLector']): answers every request with +answer+ or raises +error+, and records
    # the options it was created with and every request.
    class AiLectorDouble
      attr_reader :options, :requests

      def initialize(answer: nil, error: nil)
        @answer = answer
        @error = error
        @requests = []
      end

      def new(**options)
        @options = options
        self
      end

      def get_description(**request)
        respond(request)
      end

      def get_stock_image(**request)
        respond(request)
      end

      def get_image_annotation(**request)
        respond(request)
      end

      private

      def respond(request)
        @requests << request
        raise @error if @error

        @answer
      end
    end

    # Runs the block with +double+ as the backend every Feature['AiLector'].new answers. Through
    # Feature[] rather than the constant, so a host project's test stubs the gem's own class.
    def with_ai_lector(double, &)
      DataCycleCore::Feature['AiLector'].stub(:new, ->(**options) { double.new(**options) }, &)
    end

    # The system both image pixies' annotation is asked of and kept for (#52851), as a project names
    # it in :ai_lector: :annotation_source:.
    #
    # @return [DataCycleCore::ExternalSystem]
    def pixie_annotation_system
      DataCycleCore::ExternalSystem.find_or_create_by!(name: 'Pixie-Annotation-System') { |system| system.identifier = 'pixie-annotation-system' }
    end

    # Runs the block with +system+ as the annotation system the ai_lector backend names.
    def with_annotation_source(system = pixie_annotation_system, &)
      DataCycleCore::Feature['AiLector'].stub(:annotation_source, system, &)
    end

    # Answers every annotation request with +data+ (or raises +error+) and records the arguments it
    # was called with, so a test can assert what the endpoint asked for -- and that a second endpoint
    # asked identically, which is what keeps both on one entry of ai_lector's annotation cache.
    #
    # @param data [Hash] the annotations to answer with
    # @param error [Exception, nil] what the backend raises instead
    # @return [Array<Hash>] one entry of keyword arguments per call, in call order
    def stub_annotation(data, error: nil, &)
      double = AiLectorDouble.new(answer: data, error:)
      with_annotation_source { with_ai_lector(double, &) }
      double.requests
    end

    # Runs the block with the feature reporting an enabled + allowed configuration and the given
    # verdict for its backend dependencies, which live in plugin gems the core tests do not load.
    def with_feature(feature, dependencies_allowed: true, configuration: {}, &)
      feature.stub(:enabled?, true) do
        with_configuration(feature, configuration) do
          feature.stub(:dependencies_allowed?, ->(*) { dependencies_allowed }, &)
        end
      end
    end

    # Runs the block with the feature configured as +configuration+, allowed unless it says
    # otherwise, for every content and attribute alike -- the way a template opting attributes in
    # would, while #enabled? and the backend dependencies stay as the test app has them.
    def with_configuration(feature, configuration = {}, &)
      feature.stub(:configuration, ->(*) { { 'allowed' => true }.merge(configuration) }, &)
    end

    # The pixies that write into the edit form, disabled for the duration of the block, the way a
    # project that merges the feature without turning it on has them.
    #
    # The flags themselves are flipped rather than #allowed? being stubbed: what a rollout asks is
    # whether the surfaces around a pixie survive its :enabled: false, and #enabled? reads
    # DataCycleCore.features directly and memoizes what it found. Routes and the controller mixins
    # are wired at boot and deliberately stay -- an unconditional route that fails closed is part
    # of what this pins.
    #
    # @return [void]
    def with_pixies_disabled
      keys = PIXIES.map(&:to_sym)
      features = keys.map { |key| DataCycleCore::Feature[key.to_s.camelize] }
      original = DataCycleCore.features

      # the hash is frozen, so it is swapped rather than written into
      DataCycleCore.features = original.merge(
        keys.index_with { |key| original[key].merge('enabled' => false, 'allowed' => false) }
      )
      features.each(&:reload)

      yield
    ensure
      DataCycleCore.features = original if original
      features&.each(&:reload)
    end

    # @param with_asset [Boolean] whether the image carries an uploaded asset. Only the suggestion
    #   endpoints need one -- they derive the url they annotate from it -- so a test of the write
    #   paths saves the upload.
    def pixie_image(name, template_name: 'Bild', with_asset: true)
      data_hash = { name: }
      data_hash[:asset] = upload_image('test_rgb.jpeg').id if with_asset

      DataCycleCore::TestPreparations.create_content(template_name:, data_hash:)
    end
  end
end

ActiveSupport.on_load(:active_support_test_case) { include DataCycleCore::PixieAnnotationTestHelper }
