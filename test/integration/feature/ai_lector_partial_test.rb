# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # The text toolbar's aiLector dropdown, with the aiLector's, the compliancePixie's and the text
  # pixies' rows, renders from _ai_lector through _attribute_action_buttons, its single entry point.
  # The dummy's ai_lector stand-in allows no attribute, so the opt-in, its configuration and the
  # ability are stubbed here to make the wand render at all.
  class AiLectorPartialTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    # Grants the given DataAttribute actions on top of the user's roles for the block.
    def with_actions(*actions, &)
      ability = DataCycleCore::Ability.method(:new)
      DataCycleCore::Ability.stub(:new, ->(*args, **kwargs) { ability.call(*args, **kwargs).tap { |granted| actions.each { |action| granted.can(action, DataCycleCore::DataAttribute) } } }, &)
    end

    def with_compliance_opt_in(keys, &)
      DataCycleCore::Feature::CompliancePixie.stub(:allowed_attribute_key?, ->(_owner, key) { keys.include?(key) }, &)
    end

    before(:all) do
      @current_user = User.find_by(email: 'admin@datacycle.at')
    end

    setup do
      sign_in(@current_user)
      @content = create_content('Artikel', { name: 'Lavendel' })
    end

    test 'an opted-in text attribute renders the pixie wand with its proofing section' do
      lector = DataCycleCore::Feature::AiLector
      improvements = { 'shorten' => { title: 'Kürzen', category: 'proofing' } }

      lector.stub(:allowed_attribute_key?, ->(_content, key) { key.to_s.attribute_name_from_key == 'name' }) do
        lector.stub(:config_by_type, ->(_content, _key, type, _locale) { type == 'improvements' ? improvements : {} }) do
          with_actions(:ai_lector) { get edit_thing_path(@content) }
        end
      end

      assert_response :success
      assert_select '.ai-lector-dropdown-button', minimum: 1
      assert_select '.ai-lector-section-header', minimum: 1
    end

    # #47876: the wand stands for all pixies, so the proofingPixie has an icon of its own; the
    # targetingPixie's teaser goes into a new block, which only an attribute of a block can have.
    IMPROVEMENTS = {
      'general_improvement' => { category: 'proofing' },
      'short_text_improvement' => { category: 'targeting', new_block: { name: 'Teaser' } }
    }.freeze

    def with_improvements(attribute, &)
      lector = DataCycleCore::Feature::AiLector
      lector.stub(:allowed_attribute_key?, ->(_content, key) { key.to_s.attribute_name_from_key == attribute }) do
        lector.stub(:config_by_type, ->(_content, _key, type, _locale) { type == 'improvements' ? IMPROVEMENTS : {} }) do
          with_actions(:ai_lector, &)
        end
      end
    end

    # what each diff overlay is told about a new block, in row order
    def new_block_frames(html)
      html.css('turbo-frame.ai-lector-diff-overlay').map { |frame| JSON.parse(CGI.parse(URI(frame['src']).query)['options'].first)['as_new_block'] }
    end

    test "the proofing section has its own icon, and a content's own attribute gets no new block" do
      with_improvements('name') { get edit_thing_path(@content) }

      assert_response :success
      assert_select '.ai-lector-section-header.proofing .ai-lector-section-icon.fa-check-square-o', 1
      assert_select '.ai-lector-section-header.proofing .ai-lector-section-icon.fa-magic', 0
      # outside a block the teaser replaces the text, and its button says so
      assert_select '.ai-lector-improvement-button[data-new-block]', 0
      assert_equal [false, false], new_block_frames(response.parsed_body)
    end

    test "a block's attribute gets the new block on its row and its diff overlay" do
      content = create_content('POI', { name: 'Hotel Lavendel' })
      html = with_improvements('description') do
        post render_embedded_object_thing_path(content), xhr: true, as: :json, params: {
          content_id: content.id, content_type: content.class.table_name, key: 'thing[datahash][additional_information]',
          definition: content.schema.dig('properties', 'additional_information'), locale: 'de', index: 0,
          options: { readonly: false }
        }, headers: { referer: edit_thing_path(content) }
        Nokogiri::HTML.fragment(response.parsed_body['html'])
      end

      assert_equal({ 'name' => 'Teaser' }.to_json, html.at_css('.ai-lector-improvement-button[data-tip-key="short_text_improvement"]')['data-new-block'])
      assert_nil html.at_css('.ai-lector-improvement-button[data-tip-key="general_improvement"]')['data-new-block']
      assert_equal [false, true], new_block_frames(html)
    end

    test 'a compliance-only attribute gets the wand with one entry per check and no ai_lector sections' do
      with_compliance_opt_in(['name']) do
        with_actions(:compliance_pixie) { get edit_thing_path(@content) }
      end

      assert_response :success
      assert_select '.ai-lector-section-header.compliance', 1
      assert_select '.ai-lector-section-header.proofing', 0
      assert_select '.compliance-pixie-check-button[data-check="empco"][data-thing-id=?]', @content.id, 1
      assert_select '.compliance-pixie-check-button[data-key*="name"] .ai-lector-button-label', text: 'EmpCo-Prüfung'
      # the magnifier is the keyword optimisation's (#47876)
      assert_select '.compliance-pixie-check-button[data-key*="name"] .fa-leaf', 1
    end

    # Where the compliance checks alone open the dropdown, a text pixie joins it as a row rather than
    # keeping a second wand beside it.
    test 'a compliance-only dropdown takes the descriptionPixie in as a row' do
      offered = ->(_content, key, _user) { key == 'name' }

      DataCycleCore::Feature::DescriptionPixie.stub(:offered?, offered) do
        with_compliance_opt_in(['name']) do
          with_actions(:compliance_pixie) { get edit_thing_path(@content) }
        end
      end

      assert_response :success
      assert_select '.form-element .ai-lector-dropdown-button', 1
      assert_select '.ai-lector-dropdown .description-pixie-button', 1
      assert_select '.description-pixie-button', 1
      assert_select '.ai-lector-section-header.compliance', 1
    end

    test 'with both features one wand holds the ai_lector and the compliance sections' do
      lector = DataCycleCore::Feature::AiLector
      improvements = { 'shorten' => { title: 'Kürzen', category: 'proofing' } }

      lector.stub(:allowed_attribute_key?, ->(_content, key) { key.to_s.attribute_name_from_key == 'name' }) do
        lector.stub(:config_by_type, ->(_content, _key, type, _locale) { type == 'improvements' ? improvements : {} }) do
          with_compliance_opt_in(['name']) do
            with_actions(:ai_lector, :compliance_pixie) { get edit_thing_path(@content) }
          end
        end
      end

      assert_response :success
      assert_select '.form-element .ai-lector-dropdown-button', 1
      assert_select '.ai-lector-section-header.proofing', 1
      assert_select '.ai-lector-section-header.compliance', 1
    end

    test 'a saved and a new embedded block get the wand, naming the root content' do
      content = create_content('POI', { name: 'Hotel Lavendel', additional_information: [{ name: 'Anreise', description: '<p>Klimaneutral anreisen.</p>' }] })
      block = content.additional_information.first
      opt_in = ->(owner, key) { owner&.template_name == 'Ergänzende Information' && key == 'description' }
      # the requests the edit form makes: the embedded item, then a saved item's fields (remote-render)
      render_block = lambda do |object_ids|
        post render_embedded_object_thing_path(content), xhr: true, as: :json, params: {
          content_id: content.id, content_type: content.class.table_name, key: 'thing[datahash][additional_information]',
          definition: content.schema.dig('properties', 'additional_information'), locale: 'de', index: 0,
          options: { readonly: false }, object_ids:
        }, headers: { referer: edit_thing_path(content) }
        item = Nokogiri::HTML.fragment(response.parsed_body['html'])
        fields = item.at_css('.embedded-properties.remote-render')
        next item unless fields # a new item renders its fields inline

        post remote_render_path, xhr: true, params: {
          partial: fields['data-remote-path'], options: JSON.parse(fields['data-remote-options']),
          render_params: JSON.parse(fields['data-remote-render-params'] || '{}')
        }, headers: { referer: edit_thing_path(content) }
        fields.inner_html = response.body
        item
      end

      saved, created = DataCycleCore::Feature::CompliancePixie.stub(:allowed_attribute_key?, opt_in) do
        with_actions(:compliance_pixie) { [render_block.call([block.id]), render_block.call(nil)] }
      end

      [saved, created].each do |html|
        buttons = html.css('.compliance-pixie-check-button')

        assert_equal 1, buttons.size
        assert_equal content.id, buttons.first['data-thing-id']
        assert_match(/\[additional_information\].*\[description\]\z/, buttons.first['data-key'])
      end
      assert saved.at_css("input[name$='[id]'][value='#{block.id}']")
    end

    # A block's fields render with the block itself as parent (_single_item), so a new block inside
    # a new block owns its fields although the request names no parent_id for it.
    test 'a new block inside a new block gets the wand on its own fields' do
      content = create_content('Quiz', { name: 'Klimaquiz' })
      question = content.schema.dig('properties', 'question')
      opt_in = ->(owner, key) { owner&.template_name == 'Antwort' && key == 'text' }
      render_new = lambda do |key, definition|
        post render_embedded_object_thing_path(content), xhr: true, as: :json, params: {
          content_id: content.id, content_type: content.class.table_name, key:, definition:,
          locale: 'de', index: 0, options: { readonly: false }
        }, headers: { referer: edit_thing_path(content) }
        Nokogiri::HTML.fragment(response.parsed_body['html'])
      end

      outer, inner = DataCycleCore::Feature::CompliancePixie.stub(:allowed_attribute_key?, opt_in) do
        with_actions(:compliance_pixie) do
          [
            render_new.call('thing[datahash][question]', question),
            render_new.call('thing[datahash][question][0][datahash][accepted_answer]',
                            DataCycleCore::ThingTemplate.find_by(template_name: 'Frage').schema.dig('properties', 'accepted_answer'))
          ]
        end
      end

      assert outer.at_css('.embedded-object[data-key$="[accepted_answer]"]')
      assert_empty outer.css('.compliance-pixie-check-button')
      buttons = inner.css('.compliance-pixie-check-button')

      assert_equal 1, buttons.size
      assert_equal content.id, buttons.first['data-thing-id']
      assert_match(/\[question\]\[0\]\[datahash\]\[accepted_answer\]\[0\]\[datahash\]\[text\]\z/, buttons.first['data-key'])
    end

    # The request the "create" dialog makes once a template is chosen (new_content_dialog.js
    # renderContentForm); the unsaved content has no id, so the wand names its template.
    test 'the new-content form gets the wand, naming the template' do
      # the POI new form renders name and address only
      opt_in = ->(owner, key) { owner&.template_name == 'POI' && key == 'address[street_address]' }

      DataCycleCore::Feature::CompliancePixie.stub(:allowed_attribute_key?, opt_in) do
        with_actions(:compliance_pixie) do
          get new_thing_path, xhr: true, params: {
            key: 'new_poi', template: 'POI', locale: 'de', scope: 'backend', options: { force_render: true, prefix: 'new_poi_' }
          }, headers: { referer: root_path }
        end
      end

      assert_response :success
      body = response.parsed_body
      html = Nokogiri::HTML5.fragment(body['html'])
      buttons = html.css('.compliance-pixie-check-button')

      assert_equal 1, buttons.size
      assert_nil buttons.first['data-thing-id']
      assert_equal 'POI', buttons.first['data-template-name']
      assert_equal 'thing[datahash][address][street_address]', buttons.first['data-key']
      assert html.at_css('input[name="scope"][value="backend"]'), 'the wand reads the scope from this field'
    end

    test 'a text field of an object attribute renders the edit form, its wand keyed on the content' do
      content = create_content('POI', { name: 'Hotel Lavendel' })
      opt_in = ->(owner, key) { owner&.template_name == 'POI' && key == 'address[street_address]' }

      DataCycleCore::Feature::CompliancePixie.stub(:allowed_attribute_key?, opt_in) do
        with_actions(:compliance_pixie) { get edit_thing_path(content) }
      end

      assert_response :success
      assert_select '.compliance-pixie-check-button[data-key="thing[datahash][address][street_address]"]', 1
    end

    test 'without the ability or the opt-in there is no compliance entry' do
      with_compliance_opt_in(['name']) { get edit_thing_path(@content) }

      assert_select '.compliance-pixie-check-button', 0

      with_actions(:compliance_pixie) { get edit_thing_path(@content) }

      assert_select '.compliance-pixie-check-button', 0
    end
  end
end
