# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # #47878: the descriptionPixie's text suggestion. The language model is stubbed; what is under test
  # is what the endpoint hands it -- the content's data, the attribute's instructions, the locale
  # being written -- the guards it applies and how it shapes the answer for the editor.
  class DescriptionPixieTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    TEMPLATE_NAME = 'POI'
    ANSWER = "Ein Aussichtspunkt hoch über dem Tal.\n\nIm Sommer bewirtschaftet."

    before(:all) do
      @current_user = User.find_by(email: 'admin@datacycle.at')
    end

    setup do
      sign_in(@current_user)
      # more than a name, which alone is not written from
      @content = DataCycleCore::TestPreparations.create_content(template_name: TEMPLATE_NAME, data_hash: { name: 'Hochsteinalm', description: 'Hoch über dem Tal.', price_range: 'Jause ab 8 Euro' })
    end

    # Opts the given attributes in the way a template would, with +configuration+ for all of them.
    def with_opted_in(keys, configuration = {}, &)
      with_configuration(DataCycleCore::Feature::DescriptionPixie, { 'attribute_keys' => keys }.merge(configuration), &)
    end

    def generate(key, content: @content, locale: nil)
      post generate_description_thing_path(content), params: { attribute_key: key, locale: }.compact, headers: JSON_HEADERS
    end

    # a POI with one description block, by a name of its own: create_content answers the setup's
    # POI for the same one
    def poi_with_block(name, **data)
      DataCycleCore::TestPreparations.create_content(template_name: TEMPLATE_NAME, data_hash: { name:, additional_information: [{ name: 'Anreise', description: 'Mit dem Rad.' }], **data })
    end

    # Sets the template's, or its attribute's, own description_pixie configuration the way a template
    # import stores it. The test's rollback restores the schema but not the process-wide template
    # cache, which a test using this resets once more when it ends.
    def configure(template_name, features, attribute: nil)
      template = DataCycleCore::ThingTemplate.find_by(template_name:)
      schema = template.schema.deep_dup
      ((attribute ? schema['properties'][attribute] : schema)['features'] ||= {})['description_pixie'] = features

      template.define_singleton_method(:readonly?) { false }
      template.update_column(:schema, schema)
      DataCycleCore::ThingTemplate.reset_template_caches!
    end

    test 'it answers with the text the model wrote, as paragraphs for a rich text editor' do
      model = AiLectorDouble.new(answer: ANSWER)

      with_opted_in(['text']) { with_ai_lector(model) { generate('text') } }

      assert_response :success
      assert_equal '<p>Ein Aussichtspunkt hoch über dem Tal.</p><p>Im Sommer bewirtschaftet.</p>', response.parsed_body['text']
    end

    test 'a plain field gets the text as one line' do
      with_opted_in(['name']) { with_ai_lector(AiLectorDouble.new(answer: ANSWER)) { generate('name') } }

      assert_response :success
      assert_equal 'Ein Aussichtspunkt hoch über dem Tal. Im Sommer bewirtschaftet.', response.parsed_body['text']
    end

    test 'markup in the answer is stripped before it reaches an editor' do
      answer = '<img src=x onerror="alert(1)">Berg &amp; <b>Tal</b> & <script>x</script>'

      with_opted_in(['text']) { with_ai_lector(AiLectorDouble.new(answer:)) { generate('text') } }

      # the rich text editor pastes the answer as HTML, so the text is escaped once it is plain
      assert_equal '<p>Berg &amp; Tal &amp; x</p>', response.parsed_body['text']
    end

    test 'the model reads the content and what the attribute is for' do
      model = AiLectorDouble.new(answer: ANSWER)
      configuration = { 'length' => 'ein bis drei Sätze', 'tone' => 'sachlich', 'requirements' => 'Lage nennen' }

      with_opted_in(['description'], configuration) { with_ai_lector(model) { generate('description') } }

      request = model.requests.first
      source = JSON.parse(request[:source])

      assert_equal 'Hochsteinalm', source['name']
      # JSON-LD identity says nothing about the content and costs tokens
      assert_not source.key?('@id')
      assert_equal 'Kurzbeschreibung', request[:attribute]
      assert_equal 'ein bis drei Sätze', request[:length]
      assert_equal 'sachlich', request[:tone]
      assert_equal 'Lage nennen', request[:requirements]
    end

    test 'the field is named in the system language, whatever language is written' do
      model = AiLectorDouble.new(answer: ANSWER)

      with_opted_in(['description']) { with_ai_lector(model) { generate('description', locale: 'en') } }

      # in English the teaser is just "Text", which does not tell it from the long text
      assert_equal 'Kurzbeschreibung', model.requests.first[:attribute]
    end

    test 'an instruction that is not configured is left out' do
      model = AiLectorDouble.new(answer: ANSWER)

      with_opted_in(['text']) { with_ai_lector(model) { generate('text') } }

      assert_equal [:attribute, :source], model.requests.first.keys.sort
    end

    test ':fields: narrow the data the model reads' do
      model = AiLectorDouble.new(answer: ANSWER)

      with_opted_in(['text'], { 'fields' => ['name', 'additionalProperty'] }) { with_ai_lector(model) { generate('text') } }

      source = JSON.parse(model.requests.first[:source])

      assert_equal 'Hochsteinalm', source['name']
      assert source.key?('additionalProperty')
      assert_not source.key?('description')
    end

    test 'a content holding nothing but its name is not written from' do
      model = AiLectorDouble.new(answer: ANSWER)
      @content = DataCycleCore::TestPreparations.create_content(template_name: TEMPLATE_NAME, data_hash: { name: 'TEST POI' })

      with_opted_in(['text']) { with_ai_lector(model) { generate('text') } }

      # the backend is not asked at all: from a name alone a model could only make a text up, and
      # the editor warns of too little data instead
      assert_response :success
      assert_empty model.requests
      assert_nil response.parsed_body['text']
    end

    test 'it writes in the locale of the editor the wand sits in' do
      model = AiLectorDouble.new(answer: ANSWER)

      with_opted_in(['text']) { with_ai_lector(model) { generate('text', locale: 'en') } }

      assert_response :success
      assert_equal 'en', model.options[:locale]
      # the content has no English data yet, so the model reads the German one
      assert_equal 'Hochsteinalm', JSON.parse(model.requests.first[:source])['name']
    end

    test 'a locale the system does not have falls back to the request locale' do
      model = AiLectorDouble.new(answer: ANSWER)

      with_opted_in(['text']) { with_ai_lector(model) { generate('text', locale: 'xx') } }

      assert_equal 'de', model.options[:locale]
    end

    test 'the backend is asked through the system the pixie configures' do
      model = AiLectorDouble.new(answer: ANSWER)

      with_opted_in(['text'], { 'external_source' => 'OpenRouter Text' }) { with_ai_lector(model) { generate('text') } }

      assert_equal 'OpenRouter Text', model.options[:external_source]
      assert_equal @current_user, model.options[:current_user]
    end

    test 'a model that answers nothing answers no text' do
      with_opted_in(['text']) { with_ai_lector(AiLectorDouble.new(answer: '  ')) { generate('text') } }

      assert_response :success
      assert_nil response.parsed_body['text']
    end

    test 'a failing model is reported without what it raised' do
      error = Faraday::ConnectionFailed.new('prompt: Hochsteinalm ...')

      with_opted_in(['text']) { with_ai_lector(AiLectorDouble.new(error:)) { generate('text') } }

      assert_response :unprocessable_content
      # the ai_lector endpoint puts the whole prompt into its error message
      assert_equal I18n.t('frontend.description_pixie.failed', locale: :de), response.parsed_body['error']
    end

    test 'a model that refuses for a reason of its own is reported without what it raised' do
      # an unfinished answer, no API key, a mistyped external system
      [:unfinished, :missing_key, :unknown_source].each do |status|
        error = DataCycleCore::Generic::Common::Error::EndpointError.new('prompt: Hochsteinalm ...', nil, status)

        with_opted_in(['text']) { with_ai_lector(AiLectorDouble.new(error:)) { generate('text') } }

        assert_response :unprocessable_content
        assert_equal I18n.t('frontend.description_pixie.failed', locale: :de), response.parsed_body['error']
        assert_not_includes response.body, 'Hochsteinalm'
      end
    end

    test 'an attribute that did not opt in is refused' do
      model = AiLectorDouble.new(answer: ANSWER)

      with_opted_in(['description']) { with_ai_lector(model) { generate('text') } }

      assert_response :unauthorized
      assert_empty model.requests
    end

    test 'an attribute the user may not edit is refused' do
      model = AiLectorDouble.new(answer: ANSWER)

      with_opted_in(['text']) do
        DataCycleCore::Feature::DescriptionPixie.stub(:attribute_editable?, ->(*) { false }) do
          with_ai_lector(model) { generate('text') }
        end
      end

      assert_response :unauthorized
      assert_empty model.requests
    end

    test 'a user without the right to have the model write gets no wand and no text' do
      model = AiLectorDouble.new(answer: ANSWER)

      # the aiLector's right, which projects grant to few roles (dataPixies verwenden)
      with_opted_in(['description']) do
        DataCycleCore::Feature::DescriptionPixie.stub(:model_allowed?, ->(*) { false }) do
          get edit_thing_path(@content)

          assert_select 'button.description-pixie-button', 0

          with_ai_lector(model) { generate('description') }
        end
      end

      assert_response :unauthorized
      assert_empty model.requests
    end

    test 'an unknown content is not found' do
      with_opted_in(['text']) do
        post generate_description_thing_path(SecureRandom.uuid), params: { attribute_key: 'text' }, headers: JSON_HEADERS
      end

      assert_response :not_found
    end

    test 'a description block is written from the content it is part of' do
      model = AiLectorDouble.new(answer: ANSWER)
      poi = poi_with_block('Hochsteinalm mit Anreise')

      # the content opts its blocks in, and they are read only where its document includes them
      with_opted_in(['description'], { 'blocks' => true, 'include' => ['dc:additionalInformation'] }) do
        with_ai_lector(model) { generate('description', content: poi.additional_information.first) }
      end

      # the block is authorized and read through its content, the POI, and written for its name
      assert_response :success
      assert_equal 'Hochsteinalm mit Anreise', JSON.parse(model.requests.first[:source])['name']
      assert_equal 'Anreise', model.requests.first[:purpose]
      assert_equal '<p>Ein Aussichtspunkt hoch über dem Tal.</p><p>Im Sommer bewirtschaftet.</p>', response.parsed_body['text']
    end

    test 'a description block is authorized through the content it is part of' do
      model = AiLectorDouble.new(answer: ANSWER)
      poi = poi_with_block('Gesperrte Hochsteinalm')
      # a user who may update the block but not the content it is part of, which no role of the
      # test app makes: the request's ability refuses the content alone
      build_ability = DataCycleCore::Ability.method(:new)
      ability = lambda { |*args|
        build_ability.call(*args).tap do |built|
          built.define_singleton_method(:can?) { |action, subject, *rest| action == :update && subject.try(:id) == poi.id ? false : super(action, subject, *rest) }
        end
      }

      with_opted_in(['description'], { 'blocks' => true }) do
        DataCycleCore::Ability.stub(:new, ability) do
          with_ai_lector(model) { generate('description', content: poi.additional_information.first) }
        end
      end

      assert_response :unauthorized
      assert_empty model.requests
    end

    test 'a description block takes its data from its content and its instructions from its own template' do
      model = AiLectorDouble.new(answer: ANSWER)
      poi = poi_with_block('Hochsteinalm mit eigenen Vorgaben')
      block = poi.additional_information.first
      # stored as a template import would, unlike with_opted_in's one hash for both
      configure(TEMPLATE_NAME, { 'blocks' => true, 'include' => ['dc:additionalInformation'], 'requirements' => 'Lage nennen' })
      configure(block.template_name, { 'allowed' => true, 'requirements' => 'Anfahrt nennen' }, attribute: 'description')

      with_ai_lector(model) { generate('description', content: block) }

      assert_response :success
      request = model.requests.first

      assert_equal 'Hochsteinalm mit eigenen Vorgaben', JSON.parse(request[:source])['name']
      # the content's requirements are its own texts', not its blocks'
      assert_equal 'Anfahrt nennen', request[:requirements]
    ensure
      DataCycleCore::ThingTemplate.reset_template_caches!
    end

    test 'each attribute reads the data and the system it sets, a description block those of its content' do
      model = AiLectorDouble.new(answer: ANSWER)
      poi = poi_with_block('Hochsteinalm mit Vorgaben je Feld', description: 'Hoch über dem Tal.', price_range: 'Jause ab 8 Euro')
      configure(TEMPLATE_NAME, { 'blocks' => true, 'include' => ['dc:additionalInformation'] })
      configure(TEMPLATE_NAME, { 'allowed' => true, 'fields' => ['name', 'additionalProperty'], 'external_source' => 'OpenRouter Text' }, attribute: 'description')
      configure(TEMPLATE_NAME, { 'allowed' => true }, attribute: 'text')
      configure(poi.additional_information.first.template_name, { 'allowed' => true }, attribute: 'description')

      with_ai_lector(model) { generate('description', content: poi) }

      assert_not JSON.parse(model.requests.last[:source]).key?('description')
      assert_equal 'OpenRouter Text', model.options[:external_source]

      with_ai_lector(model) { generate('text', content: poi) }

      assert JSON.parse(model.requests.last[:source]).key?('description')
      assert_nil model.options[:external_source]

      # read under additional_information, not narrowed to the teaser's :fields:
      with_ai_lector(model) { generate('description', content: poi.additional_information.first) }
      source = JSON.parse(model.requests.last[:source])

      assert_equal 3, model.requests.size
      assert_equal 'Hoch über dem Tal.', source['description']
      assert_equal 'Mit dem Rad.', source.dig('dc:additionalInformation', 0, 'description')
    ensure
      DataCycleCore::ThingTemplate.reset_template_caches!
    end

    test 'a description block several contents share is not written, as it is not known for which' do
      model = AiLectorDouble.new(answer: ANSWER)
      block = poi_with_block('Hochsteinalm mit geteiltem Block').additional_information.first
      other = DataCycleCore::TestPreparations.create_content(template_name: TEMPLATE_NAME, data_hash: { name: 'Zweite Alm mit demselben Block' })
      # as ReusableEmbedded links one block into a second content
      DataCycleCore::ContentContent.create!(content_a_id: other.id, relation_a: 'additional_information', content_b_id: block.id, order_a: 0)

      with_opted_in(['description'], { 'blocks' => true }) { with_ai_lector(model) { generate('description', content: block) } }

      assert_response :unauthorized
      assert_empty model.requests
    end

    test 'a description block is refused where no content opts its blocks in or owns it' do
      model = AiLectorDouble.new(answer: ANSWER)
      block = poi_with_block('Hochsteinalm ohne Blöcke').additional_information.first

      # the block template is embedded by templates that configure no source data for it
      with_opted_in(['description']) { with_ai_lector(model) { generate('description', content: block) } }

      assert_response :unauthorized

      # a block whose content's link is gone
      DataCycleCore::ContentContent.where(content_b_id: block.id).delete_all
      with_opted_in(['description'], { 'blocks' => true }) { with_ai_lector(model) { generate('description', content: block) } }

      assert_response :unauthorized
      assert_empty model.requests
    end

    test 'where the aiLector offers its dropdown, the wand is a row of it' do
      with_opted_in(['description']) do
        DataCycleCore::Feature::AiLector.stub(:allowed_attribute_key?, ->(*) { true }) { get edit_thing_path(@content) }
      end

      assert_response :success
      # one wand per attribute: the aiLector's, with the descriptionPixie among its rows
      assert_select '.ai-lector-dropdown .ai-lector-section-header.text-pixie .ai-lector-section-title', 'descriptionPixie'
      assert_select '.ai-lector-dropdown .ai-lector-row button.description-pixie-button[data-attribute-key=?]', 'description', 1
      assert_select 'button.description-pixie-button[data-attribute-key=?]', 'description', 1
      # the wand is the dropdown's own button; in its menu the pixie shows what it writes (#47876)
      assert_select '.ai-lector-dropdown .ai-lector-section-header.text-pixie .fa-file-text-o', 1
      assert_select '.ai-lector-dropdown button.description-pixie-button .fa-file-text-o', 1
      assert_select '.ai-lector-dropdown .text-pixie .fa-magic', 0
    end

    test 'without the aiLector the wand stays beside the field' do
      with_opted_in(['description']) { get edit_thing_path(@content) }

      assert_response :success
      assert_select 'button.description-pixie-button[data-attribute-key=?] .fa-magic', 'description', 1
    end

    test 'the edit form renders a generate button on every opted-in attribute' do
      with_opted_in(['description', 'name']) { get edit_thing_path(@content) }

      assert_response :success
      # description is a rich text editor, name a plain string field -- both toolbars carry it
      assert_select 'button.description-pixie-button[data-attribute-key=?][data-pixie=?]', 'description', 'description_pixie', 1
      assert_select 'button.description-pixie-button[data-attribute-key=?]', 'name', 1
      assert_select 'button.description-pixie-button[data-attribute-key=?]', 'text', 0
      assert_select 'button.description-pixie-button[data-thing-id=?]', @content.id
    end

    test 'the wand of a description block asks for the block, not for its content' do
      poi = poi_with_block('Hochsteinalm mit Blockformular')
      block = poi.additional_information.first

      # a saved block's form is loaded the way the browser loads it
      with_opted_in(['description'], { 'blocks' => true }) do
        get edit_thing_path(poi)
        properties = css_select(".content-object-item[data-id='#{block.id}'] .embedded-properties").first

        post remote_render_path, xhr: true, as: :json, params: {
          partial: properties['data-remote-path'],
          options: JSON.parse(properties['data-remote-options'])
        }, headers: { referer: edit_thing_path(poi) }
      end

      assert_response :success
      buttons = Nokogiri::HTML.fragment(response.body).css('button.description-pixie-button')

      assert_equal [block.id], buttons.pluck('data-thing-id')
    end

    test 'the form of a new content renders no button, there being no stored data to write from' do
      template = DataCycleCore::ThingTemplate.find_by(template_name: TEMPLATE_NAME).template_thing

      # the create dialog's form, reached the way the dialog reaches it; it renders the title among
      # few others, not the descriptions
      with_opted_in(['name']) do
        post remote_render_path, xhr: true, params: {
          partial: 'data_cycle_core/contents/new/shared/new_form',
          options: {
            scope: 'backend',
            options: { render_attributes: true },
            template: { class: template.class.name, attributes: template.attributes }
          }
        }, headers: { referer: root_path }
      end

      assert_response :success
      body = response.parsed_body
      fragment = Nokogiri::HTML5.fragment(body.is_a?(::Hash) ? body['html'] : response.body)

      # the editor the wand would sit in is there, so only the guard can keep the wand away
      assert_predicate fragment.css('.form-element[data-key$="[name]"]'), :present?, 'expected the title editor'
      assert_nil fragment.at_css('.description-pixie-button')
    end
  end
end
