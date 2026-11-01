# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # #47882: the stockPixie's two endpoints. The image model is stubbed; what is under test is what
  # the endpoints hand it, the guards they apply, and that only an accepted image becomes a content.
  # What the feature creates is under test in test/models/feature/stock_pixie_test.rb.
  class StockPixieTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    PIXIE = DataCycleCore::Feature::StockPixie
    IMAGE = { data: Base64.strict_encode64(File.binread(File.join(DataCycleCore::TestPreparations::ASSETS_PATH, 'images', 'test_rgb.jpeg'))), media_type: 'image/jpeg' }.freeze

    before(:all) do
      @current_user = User.find_by(email: 'admin@datacycle.at')
    end

    setup do
      sign_in(@current_user)
      @content = DataCycleCore::TestPreparations.create_content(template_name: 'POI', data_hash: { name: 'Hochsteinalm', description: 'Hoch über dem Tal.' })
    end

    def with_opted_in(configuration = {}, &)
      with_configuration(PIXIE, STOCK_PIXIE_OPTED_IN.merge(configuration), &)
    end

    # A request ability that refuses to create an image and grants the rest as it would.
    def without_create_right(&)
      build_ability = DataCycleCore::Ability.method(:new)
      ability = lambda { |*args|
        build_ability.call(*args).tap do |built|
          built.define_singleton_method(:can?) { |action, subject, *rest| action == :create && subject.try(:template_name) == 'Bild' ? false : super(action, subject, *rest) }
        end
      }

      DataCycleCore::Ability.stub(:new, ability, &)
    end

    def generate(model = AiLectorDouble.new(answer: IMAGE), key: 'image', note: nil)
      with_opted_in { with_ai_lector(model) { post generate_stock_image_thing_path(@content), params: { attribute_key: key, note: }.compact, headers: JSON_HEADERS } }
    end

    def accept(image:, signature:, key: 'image')
      with_opted_in { post accept_stock_image_thing_path(@content), params: { attribute_key: key, stock_image: image, signature: }, headers: JSON_HEADERS }
    end

    test 'the edit form offers the wand beside the image attribute' do
      with_opted_in { get edit_thing_path(@content) }

      assert_select 'button.stock-pixie-button[data-attribute-key="image"]', 1
      # rendered inside the edit form, where the parser drops a form of its own and the note would
      # otherwise be saved with the content
      assert_select '.stock-pixie-overlay form', 0
      assert_select '.stock-pixie-overlay textarea.stock-pixie-note:not([name])', 1
      assert_select '.stock-pixie-overlay button.stock-pixie-new-version[type=button]', 1
      assert_select '.stock-pixie-overlay button.stock-pixie-accept[type=button]', 1
    end

    test 'it answers with the drawn image and what accepting it requires' do
      model = AiLectorDouble.new(answer: IMAGE)

      generate(model, note: 'Winterstimmung')

      assert_response :success
      assert response.parsed_body['image'].start_with?('data:image/jpeg;base64,')
      assert_predicate response.parsed_body['signature'], :present?
      assert_equal 'Winterstimmung', model.requests.first[:note]
      assert_equal 'Hochsteinalm', JSON.parse(model.requests.first[:source])['name']
      assert_equal @current_user, model.options[:current_user]
    end

    test 'drawing an image stores nothing' do
      assert_no_difference -> { DataCycleCore::Thing.where(template_name: 'Bild').count } do
        assert_no_difference -> { DataCycleCore::Asset.count } do
          generate
        end
      end

      assert_response :success
    end

    test 'a content that says too little answers no image' do
      model = AiLectorDouble.new(answer: IMAGE)
      @content = DataCycleCore::TestPreparations.create_content(template_name: 'POI', data_hash: { name: 'TEST POI' })

      generate(model)

      assert_response :success
      assert_nil response.parsed_body['image']
      assert_empty model.requests
    end

    test 'a model that drew nothing has failed' do
      generate(AiLectorDouble.new)

      # not too little data, which is what an empty answer tells the editor
      assert_response :unprocessable_content
      assert_equal I18n.t('frontend.stock_pixie.failed', locale: :de), response.parsed_body['error']
    end

    test 'a failing model is reported without what it raised' do
      generate(AiLectorDouble.new(error: Faraday::ConnectionFailed.new('prompt: Hochsteinalm ...')))

      assert_response :unprocessable_content
      # the ai_lector endpoint puts the whole prompt into its error message
      assert_equal I18n.t('frontend.stock_pixie.failed', locale: :de), response.parsed_body['error']
    end

    test 'an attribute that did not opt in is refused' do
      model = AiLectorDouble.new(answer: IMAGE)

      generate(model, key: 'logo')

      assert_response :unauthorized
      assert_empty model.requests
    end

    test 'a user without the right to have the model draw gets no wand and no image' do
      model = AiLectorDouble.new(answer: IMAGE)

      PIXIE.stub(:model_allowed?, ->(*) { false }) do
        with_opted_in { get edit_thing_path(@content) }

        assert_select 'button.stock-pixie-button', 0

        generate(model)
      end

      assert_response :unauthorized
      assert_empty model.requests
    end

    test 'a user who may not create an image gets no wand and no image' do
      model = AiLectorDouble.new(answer: IMAGE)

      without_create_right do
        with_opted_in { get edit_thing_path(@content) }

        assert_select 'button.stock-pixie-button', 0

        generate(model)

        assert_response :unauthorized

        accept(image: 'data:image/jpeg;base64,', signature: 'forged')

        assert_response :unauthorized
      end

      assert_empty model.requests
    end

    test 'an accepted image is created and answered for the attribute to link it' do
      generate
      drawn = response.parsed_body

      assert_difference -> { DataCycleCore::Thing.where(template_name: 'Bild').count }, 1 do
        accept(image: drawn['image'], signature: drawn['signature'])
      end

      assert_response :success

      image = DataCycleCore::Thing.find(response.parsed_body['id'])

      assert_equal 'Hochsteinalm', image.name
      # linked by the form's save, like an uploaded one
      assert_not_includes @content.reload.image.pluck(:id), image.id
    end

    test 'an image that was not drawn so is refused' do
      generate
      drawn = response.parsed_body

      assert_no_difference -> { DataCycleCore::Thing.where(template_name: 'Bild').count } do
        accept(image: "data:image/jpeg;base64,#{Base64.strict_encode64('ein Foto')}", signature: drawn['signature'])
      end

      assert_response :unprocessable_content
      assert_equal I18n.t('frontend.stock_pixie.expired', locale: :de), response.parsed_body['error']
    end

    test 'an image that fails an upload validation is refused with its message' do
      generate
      drawn = response.parsed_body
      # a project's bound, e.g. a minimum resolution, which the drawn image is below
      validations = { image: { resolution: { min: 1_000_000_000 } } }.with_indifferent_access

      DataCycleCore.stub(:uploader_validations, validations) { accept(image: drawn['image'], signature: drawn['signature']) }

      assert_response :unprocessable_content
      assert_includes response.parsed_body['error'], 'Minimale Auflösung (Breite x Höhe): 1.000.000.000'
      # the dialog shows the message as text
      assert_not_includes response.parsed_body['error'], '<span'
    end

    test 'an image content that fails its validation is refused with its message' do
      generate
      drawn = response.parsed_body
      # validated in the language the content is read in, which need not be the request's
      invalid = ->(*) { DataCycleCore::Thing.new(template_name: 'Bild').tap { |thing| I18n.with_locale(:en) { thing.errors.add(:base, 'Copyright fehlt') } } }

      DataCycleCore::DataHashService.stub(:create_internal_object, invalid) { accept(image: drawn['image'], signature: drawn['signature']) }

      assert_response :unprocessable_content
      assert_equal 'Copyright fehlt', response.parsed_body['error']
    end

    test 'accepting is refused where the wand is' do
      generate
      drawn = response.parsed_body

      PIXIE.stub(:model_allowed?, ->(*) { false }) { accept(image: drawn['image'], signature: drawn['signature']) }

      assert_response :unauthorized
    end
  end
end
