# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # #47881: the text suggestion endpoint. One annotation carries focus point and texts, so the
  # imageDescriptionPixie reads the same annotation the annotationPixie already asks for -- which only
  # pays off while both ask with identical arguments (ai_lector caches per system, url, languages and
  # tags, #52851), and both ask for the one locale being edited. The backend is stubbed; what is under
  # test is the request the endpoint builds, the guards it applies, how it maps the annotation onto the
  # attribute being filled and what it says when the annotation fails.
  class ImageDescriptionPixieTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    TEMPLATE_NAME = 'Bild'
    NON_IMAGE_TEMPLATE_NAME = 'Artikel'
    ANNOTATION = {
      'alt_text' => { 'de' => 'Ein Feld voller Lavendel', 'en' => 'A field of lavender' },
      'title' => { 'de' => 'Lavendelfeld', 'en' => 'Lavender field' },
      'captions' => { 'de' => 'Lavendel im Abendlicht', 'en' => 'Lavender at dusk' },
      'focus_point' => { 'x' => 0.25, 'y' => 0.75 }
    }.freeze

    before(:all) do
      @current_user = User.find_by(email: 'admin@datacycle.at')
    end

    setup do
      sign_in(@current_user)
      @content = pixie_image('ImageDescriptionPixie', template_name: TEMPLATE_NAME)
    end

    # Opts the given attributes in the way a template would, for the duration of the block. The
    # dependencies stay the configured ones, so #allowed? still holds the pixie to its backend.
    def with_text_properties(properties, &)
      configuration = {
        'allowed' => true,
        'attribute_keys' => properties.keys,
        'dependencies' => DataCycleCore.features.dig(:image_description_pixie, :dependencies)
      }.with_indifferent_access

      DataCycleCore::Feature::ImageDescriptionPixie.stub(:configuration, lambda { |_content = nil, key = nil|
        key.nil? ? configuration : configuration.merge('source' => properties[key.to_s])
      }, &)
    end

    # What the computed ALT label is configured to generate, which the endpoints must not read.
    def with_feature_languages(languages, &)
      DataCycleCore::Feature::ImageDescriptionPixie.stub(:generate_languages, ->(*) { languages }, &)
    end

    # An annotation already kept for the content (image_annotations), as a backfilled image has one.
    # The content is shared by the class's tests (create_content finds it by name), so the row goes
    # again afterwards.
    def with_stored_annotation(data, picture_digest: nil)
      annotation = DataCycleCore::ImageAnnotation.create!(thing: @content, external_system: pixie_annotation_system, producer: 'Pixie-Annotation-System', data:, picture_digest:)
      yield
    ensure
      annotation&.destroy
    end

    # @return [String] the message the endpoint answered a failed annotation with
    def annotation_error(error)
      with_text_properties('description' => 'alt_text') do
        stub_annotation(nil, error:) do
          post description_suggestion_things_path, params: { thing_id: @content.id }, headers: JSON_HEADERS
        end
      end

      assert_response :unprocessable_content
      response.parsed_body['error']
    end

    def endpoint_error(status)
      DataCycleCore::Generic::Common::Error::EndpointError.new('failed', nil, status)
    end

    test 'it answers with one suggestion per opted-in attribute, keyed by locale' do
      # the three text attributes Bild opts in (datacycle-feature-ai_lector's template set): every one
      # of them is read from the same annotation
      with_text_properties('description' => 'alt_text', 'name' => 'title', 'caption' => 'captions') do
        stub_annotation(ANNOTATION) do
          post description_suggestion_things_path, params: { thing_id: @content.id }, headers: JSON_HEADERS
        end
      end

      assert_response :success
      texts = response.parsed_body['texts']

      # keyed by locale, but only the one being edited: the editor a wand sits in writes that
      # translation and nothing else. description is a rich text editor, which takes HTML.
      assert_equal({ 'de' => '<p>Ein Feld voller Lavendel</p>' }, texts['description'])
      assert_equal({ 'de' => 'Lavendelfeld' }, texts['name'])
      assert_equal({ 'de' => 'Lavendel im Abendlicht' }, texts['caption'])
    end

    test 'an attribute that did not opt in is not suggested' do
      with_text_properties('description' => 'alt_text') do
        stub_annotation(ANNOTATION) do
          post description_suggestion_things_path, params: { thing_id: @content.id }, headers: JSON_HEADERS
        end
      end

      assert_response :success
      assert_equal ['description'], response.parsed_body['texts'].keys
    end

    test 'it asks the annotation service for the one locale being edited' do
      calls = nil

      with_text_properties('description' => 'alt_text') do
        calls = stub_annotation(ANNOTATION) do
          post description_suggestion_things_path, params: { thing_id: @content.id }, headers: JSON_HEADERS
        end
      end

      assert_equal 1, calls.size
      # every further language is a vision call of its own, and the editor has nowhere to put it
      assert_equal ['de'], calls.first[:languages]
      assert_equal @content.virtual_web_url, calls.first[:image_url]
    end

    test 'a wand in another translation of the attribute asks for that locale' do
      calls = nil

      with_text_properties('description' => 'alt_text') do
        calls = stub_annotation(ANNOTATION) do
          post description_suggestion_things_path, params: { thing_id: @content.id, locale: 'en' }, headers: JSON_HEADERS
        end
      end

      # the form renders the other translations without reloading, so the request names the locale
      # of the editor the wand sits in rather than the one the backend is read in
      assert_equal ['en'], calls.first[:languages]
      assert_equal({ 'en' => '<p>A field of lavender</p>' }, response.parsed_body.dig('texts', 'description'))
    end

    test 'a locale the system does not have falls back to the request locale' do
      calls = nil

      with_text_properties('description' => 'alt_text') do
        calls = stub_annotation(ANNOTATION) do
          post description_suggestion_things_path, params: { thing_id: @content.id, locale: 'xx' }, headers: JSON_HEADERS
        end
      end

      assert_equal ['de'], calls.first[:languages]
    end

    test 'an imported image is annotated from its own url, having no asset of its own' do
      # what Wikidata and Canto (#49225) deliver: the file stays where it is and the Bild carries
      # its url. Before this the endpoint asked the asset for a url, got nil, and answered
      # "Keine Daten angegeben für Bild" on every imported image.
      imported = DataCycleCore::TestPreparations.create_content(template_name: TEMPLATE_NAME, data_hash: { name: 'Imported' })
      imported.update_columns(metadata: (imported.metadata || {}).merge('content_url' => 'https://cdn.example.org/imported.jpg'))
      imported.reload
      calls = nil

      assert_nil imported.asset

      with_text_properties('description' => 'alt_text') do
        calls = stub_annotation(ANNOTATION) do
          post focus_point_suggestion_things_path, params: { thing_id: imported.id }, headers: JSON_HEADERS
        end
      end

      assert_response :success
      assert_equal 1, calls.size
      # the computed label's order of parameters, so both read one annotation: the imgproxy web
      # version where the content has one, content_url behind it
      assert_equal imported.virtual_web_url, calls.first[:image_url]
    end

    test 'a focus point request asks for one language, whatever the texts pixie is configured for' do
      calls = nil

      with_feature_languages(['de', 'en']) do
        with_text_properties('description' => 'alt_text') do
          calls = stub_annotation(ANNOTATION) do
            post focus_point_suggestion_things_path, params: { thing_id: @content.id }, headers: JSON_HEADERS
          end
        end
      end

      assert_response :success
      assert_equal 1, calls.size
      # a focus point is the same point in every language, and one is the floor: PixieLens answers
      # an absent :languages: with its own default of [de, en], so leaving the field out would buy
      # a second language of text nobody reads
      assert_equal ['de'], calls.first[:languages]
    end

    test 'the focus point and the texts of one image are asked for identically, so they share the cache' do
      calls = nil

      with_text_properties('description' => 'alt_text') do
        calls = stub_annotation(ANNOTATION) do
          post focus_point_suggestion_things_path, params: { thing_id: @content.id }, headers: JSON_HEADERS
          post description_suggestion_things_path, params: { thing_id: @content.id }, headers: JSON_HEADERS
        end
      end

      assert_equal 2, calls.size
      assert_equal calls.first, calls.second, 'both endpoints have to hit the same entry of the annotation cache'
    end

    test 'an attribute the service returned nothing for is omitted' do
      with_text_properties('description' => 'alt_text', 'caption' => 'captions') do
        stub_annotation(ANNOTATION.except('captions')) do
          post description_suggestion_things_path, params: { thing_id: @content.id }, headers: JSON_HEADERS
        end
      end

      assert_response :success
      assert_equal ['description'], response.parsed_body['texts'].keys
    end

    test 'a bare string is offered under the locale it was asked for' do
      with_text_properties('description' => 'alt_text') do
        stub_annotation({ 'alt_text' => 'A field of lavender' }) do
          post description_suggestion_things_path, params: { thing_id: @content.id, locale: 'en' }, headers: JSON_HEADERS
        end
      end

      assert_response :success
      # a provider answering without a language claims none, and the editor looks its suggestion up
      # by the locale it edits
      assert_equal({ 'en' => '<p>A field of lavender</p>' }, response.parsed_body.dig('texts', 'description'))
    end

    test 'a stored annotation answers without asking the service' do
      calls = nil

      with_text_properties('description' => 'alt_text') do
        with_stored_annotation(ANNOTATION) do
          calls = stub_annotation(ANNOTATION) do
            post description_suggestion_things_path, params: { thing_id: @content.id }, headers: JSON_HEADERS
          end
        end
      end

      assert_response :success
      # a backfilled image has been annotated once already, and the row outlives the three day
      # cache ai_lector keeps -- so the wand costs nothing and answers at once
      assert_empty calls
      assert_equal({ 'de' => '<p>Ein Feld voller Lavendel</p>' }, response.parsed_body.dig('texts', 'description'))
    end

    # The annotation of a replaced picture would suggest the old picture's texts (#52851).
    test 'a stored annotation of another picture asks the service' do
      calls = nil

      with_text_properties('description' => 'alt_text') do
        with_stored_annotation({ 'alt_text' => { 'de' => 'Das alte Bild' } }, picture_digest: 'of another picture') do
          calls = stub_annotation(ANNOTATION) do
            post description_suggestion_things_path, params: { thing_id: @content.id }, headers: JSON_HEADERS
          end
        end
      end

      assert_response :success
      assert_equal 1, calls.size
      assert_equal({ 'de' => '<p>Ein Feld voller Lavendel</p>' }, response.parsed_body.dig('texts', 'description'))
    end

    # Datenhafen Bodensee and Kärnten Werbung run both image pixies without the embedding feature.
    test 'both wands answer with the embedding feature switched off' do
      with_embedding_disabled do
        with_text_properties('description' => 'alt_text') do
          stub_annotation(ANNOTATION) do
            post description_suggestion_things_path, params: { thing_id: @content.id }, headers: JSON_HEADERS

            assert_response :success

            post focus_point_suggestion_things_path, params: { thing_id: @content.id }, headers: JSON_HEADERS

            assert_response :success
          end
        end
      end
    end

    # The features hash is frozen, so it is swapped rather than written into; #enabled? is memoized,
    # so every feature whose answer depends on embedding's is reloaded.
    def with_embedding_disabled
      original = DataCycleCore.features
      features = [DataCycleCore::Feature::Embedding, DataCycleCore::Feature::ImageDescriptionPixie, DataCycleCore::Feature::AnnotationPixie]
      DataCycleCore.features = original.merge(embedding: original[:embedding].merge('enabled' => false, 'allowed' => false))
      features.each(&:reload)

      yield
    ensure
      DataCycleCore.features = original if original
      features&.each(&:reload)
    end

    test 'a stored annotation without the locale being edited still asks the service' do
      calls = nil

      with_text_properties('description' => 'alt_text') do
        with_stored_annotation({ 'alt_text' => { 'de' => 'Ein Feld voller Lavendel' } }) do
          calls = stub_annotation(ANNOTATION) do
            post description_suggestion_things_path, params: { thing_id: @content.id, locale: 'en' }, headers: JSON_HEADERS
          end
        end
      end

      assert_response :success
      # the label was generated in German alone, which cannot fill an English editor: asking the
      # service is the point of this click
      assert_equal ['en'], calls.first[:languages]
      assert_equal({ 'en' => '<p>A field of lavender</p>' }, response.parsed_body.dig('texts', 'description'))
    end

    test 'a stored focus point answers the focus point endpoint whatever it was generated for' do
      calls = nil

      with_text_properties('description' => 'alt_text') do
        with_stored_annotation({ 'focus_point' => { 'x' => 0.25, 'y' => 0.75 } }) do
          calls = stub_annotation(ANNOTATION) do
            post focus_point_suggestion_things_path, params: { thing_id: @content.id }, headers: JSON_HEADERS
          end
        end
      end

      assert_response :success
      assert_empty calls
      assert_equal({ 'x' => 0.25, 'y' => 0.75 }, response.parsed_body['focus_point'])
    end

    test 'a stored annotation without a focus point asks the service for one' do
      calls = nil

      with_text_properties('description' => 'alt_text') do
        with_stored_annotation({ 'alt_text' => { 'de' => 'Ein Feld voller Lavendel' } }) do
          calls = stub_annotation(ANNOTATION) do
            post focus_point_suggestion_things_path, params: { thing_id: @content.id }, headers: JSON_HEADERS
          end
        end
      end

      assert_response :success
      assert_equal 1, calls.size
      assert_equal({ 'x' => 0.25, 'y' => 0.75 }, response.parsed_body['focus_point'])
    end

    test 'it works for an asset that has no content yet' do
      asset = upload_image('test_rgb.jpeg')
      calls = nil

      with_text_properties('description' => 'alt_text') do
        calls = stub_annotation(ANNOTATION) do
          post description_suggestion_things_path, params: { asset_id: asset.id, template_name: TEMPLATE_NAME }, headers: JSON_HEADERS
        end
      end

      assert_response :success
      assert_equal asset.web_url, calls.first[:image_url]
      assert_predicate response.parsed_body.dig('texts', 'description'), :present?
    end

    test 'the image url is derived from the asset, never from the request' do
      asset = upload_image('test_rgb.jpeg')
      calls = nil

      with_text_properties('description' => 'alt_text') do
        calls = stub_annotation(ANNOTATION) do
          post description_suggestion_things_path, params: {
            asset_id: asset.id,
            template_name: TEMPLATE_NAME,
            image_url: 'https://attacker.example.org/expensive.jpg'
          }, headers: JSON_HEADERS
        end
      end

      assert_equal asset.web_url, calls.first[:image_url]
    end

    test 'a language the request did not ask for is not offered' do
      with_text_properties('description' => 'alt_text') do
        stub_annotation({ 'alt_text' => { 'de' => 'Ein Feld voller Lavendel', 'it' => 'Un campo di lavanda' } }) do
          post description_suggestion_things_path, params: { thing_id: @content.id }, headers: JSON_HEADERS
        end
      end

      assert_response :success
      # the service answers 'it' whenever an earlier request asked for it and the answer is still
      # cached; the editor being filled is German either way
      assert_equal({ 'de' => '<p>Ein Feld voller Lavendel</p>' }, response.parsed_body.dig('texts', 'description'))
    end

    test 'an enabled service answering with nothing is reported as a failed description, not as a missing feature' do
      with_text_properties('description' => 'alt_text') do
        stub_annotation(nil) do
          post description_suggestion_things_path, params: { thing_id: @content.id }, headers: JSON_HEADERS
        end
      end

      assert_response :unprocessable_content
      assert_equal 'Fehler beim Abruf der Bildbeschreibung.', response.parsed_body['error']
    end

    # #52851: a failed annotation names the image description and, where it is known, the cause -
    # never "Embedding" (validation.errors.image_annotation_*).
    test 'a failed annotation says why, where the cause is known' do
      assert_equal 'Fehler beim Abruf der Bildbeschreibung: Das Bild ist für den Anbieter nicht erreichbar.', annotation_error(endpoint_error(:unreachable_image))
      assert_equal 'Fehler beim Abruf der Bildbeschreibung: Für Pixie-Annotation-System ist kein gültiger API-Key hinterlegt.', annotation_error(endpoint_error(:missing_key))
      assert_equal 'Fehler beim Abruf der Bildbeschreibung: Für Pixie-Annotation-System ist kein gültiger API-Key hinterlegt.', annotation_error(endpoint_error(401)), 'a key the provider refuses'
      assert_equal 'Fehler beim Abruf der Bildbeschreibung: Pixie-Annotation-System meldet einen Fehler (402).', annotation_error(endpoint_error(402))
      assert_equal 'Fehler beim Abruf der Bildbeschreibung: Pixie-Annotation-System meldet einen Fehler (TimeoutError).', annotation_error(Faraday::TimeoutError.new('timed out'))
      assert_equal 'Fehler beim Abruf der Bildbeschreibung: Es ist kein Anbieter für die Bildbeschreibung eingerichtet.', annotation_error(endpoint_error(:unknown_source))
      assert_equal 'Fehler beim Abruf der Bildbeschreibung: Es ist kein Anbieter für die Bildbeschreibung eingerichtet.', annotation_error(endpoint_error(:invalid_source)), 'a system without the credentials its client takes'
      assert_equal 'Fehler beim Abruf der Bildbeschreibung.', annotation_error(endpoint_error(:invalid_response))
    end

    test 'without an annotation system the wand says so instead of asking another model' do
      calls = nil

      with_text_properties('description' => 'alt_text') do
        DataCycleCore::Feature['AiLector'].stub(:annotation_source, nil) do
          calls = with_ai_lector_requests do
            post description_suggestion_things_path, params: { thing_id: @content.id }, headers: JSON_HEADERS
          end
        end
      end

      assert_response :unprocessable_content
      assert_equal 'Fehler beim Abruf der Bildbeschreibung: Es ist kein Anbieter für die Bildbeschreibung eingerichtet.', response.parsed_body['error']
      # Feature['AiLector'].new without a system would ask the ai_lector's own :external_source:
      assert_empty calls
    end

    test 'the annotation is asked of the annotation system' do
      double = PixieAnnotationTestHelper::AiLectorDouble.new(answer: ANNOTATION)

      with_text_properties('description' => 'alt_text') do
        with_annotation_source do
          with_ai_lector(double) do
            post description_suggestion_things_path, params: { thing_id: @content.id }, headers: JSON_HEADERS
          end
        end
      end

      assert_response :success
      assert_equal 'Pixie-Annotation-System', double.options[:external_source]
    end

    # Runs the block with a backend that records whether it is asked at all.
    def with_ai_lector_requests(&)
      double = PixieAnnotationTestHelper::AiLectorDouble.new(answer: ANNOTATION)
      with_ai_lector(double, &)
      double.requests
    end

    test 'an annotation the service shaped differently answers empty instead of failing' do
      with_text_properties('description' => 'alt_text') do
        stub_annotation(['not', 'a', 'hash']) do
          post description_suggestion_things_path, params: { thing_id: @content.id }, headers: JSON_HEADERS
        end
      end

      assert_response :success
      assert_empty response.parsed_body['texts']
    end

    test 'markup in a suggestion is stripped before it reaches an editor' do
      with_text_properties('description' => 'alt_text') do
        stub_annotation({ 'alt_text' => { 'de' => '<img src=x onerror="alert(1)">Ein Feld voller Lavendel' } }) do
          post description_suggestion_things_path, params: { thing_id: @content.id }, headers: JSON_HEADERS
        end
      end

      assert_response :success
      # the rich text editor's import pastes what it is given as HTML, so the service's answer must
      # never carry markup
      assert_equal({ 'de' => '<p>Ein Feld voller Lavendel</p>' }, response.parsed_body.dig('texts', 'description'))
    end

    test 'markup hidden in entities reaches a rich text editor escaped' do
      with_text_properties('description' => 'alt_text') do
        stub_annotation({ 'alt_text' => { 'de' => '&lt;img src=x onerror="alert(1)"&gt;Lavendel' } }) do
          post description_suggestion_things_path, params: { thing_id: @content.id }, headers: JSON_HEADERS
        end
      end

      # stripping the tags decodes the entities, and Quill sets what it pastes as innerHTML
      assert_equal({ 'de' => '<p>&lt;img src=x onerror=&quot;alert(1)&quot;&gt;Lavendel</p>' }, response.parsed_body.dig('texts', 'description'))
    end

    test 'it suggests nothing for an attribute the user may not edit' do
      with_text_properties('description' => 'alt_text') do
        DataCycleCore::Feature::ImageDescriptionPixie.stub(:attribute_editable?, ->(*) { false }) do
          stub_annotation(ANNOTATION) do
            post description_suggestion_things_path, params: { thing_id: @content.id }, headers: JSON_HEADERS
          end
        end
      end

      assert_response :success
      assert_empty response.parsed_body['texts']
    end

    test 'the edit form renders a generate button on every opted-in attribute' do
      with_text_properties('description' => 'alt_text', 'name' => 'title', 'caption' => 'captions') do
        get edit_thing_path(@content)
      end

      assert_response :success
      # description is a text editor, name and caption are plain string fields -- both toolbars carry
      # the button
      assert_select 'button.image-description-pixie-button[data-attribute-key=?]', 'description', 1
      assert_select 'button.image-description-pixie-button[data-attribute-key=?]', 'name', 1
      assert_select 'button.image-description-pixie-button[data-attribute-key=?]', 'caption', 1
      assert_select 'button.image-description-pixie-button[data-thing-id=?]', @content.id
    end

    test 'the edit form renders no button for an attribute that did not opt in' do
      with_text_properties('description' => 'alt_text') do
        get edit_thing_path(@content)
      end

      assert_response :success
      assert_select 'button.image-description-pixie-button[data-attribute-key=?]', 'description', 1
      assert_select 'button.image-description-pixie-button[data-attribute-key=?]', 'caption', 0
    end

    test 'it refuses a non-image template' do
      post description_suggestion_things_path, params: { asset_id: upload_image('test_rgb.jpeg').id, template_name: NON_IMAGE_TEMPLATE_NAME }, headers: JSON_HEADERS

      assert_response :unauthorized
    end

    test 'it refuses an unknown asset' do
      post description_suggestion_things_path, params: { asset_id: SecureRandom.uuid, template_name: TEMPLATE_NAME }, headers: JSON_HEADERS

      assert_response :not_found
    end
  end
end
