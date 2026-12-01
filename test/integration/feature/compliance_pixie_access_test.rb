# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Who reaches the compliancePixie's routes at all, and how deep a descriptor resolves: a viewer
  # without :show, a content created under a creatable scope, a feature disabled at boot, a
  # text inside an object attribute and blocks nested two levels deep. The check service is
  # stubbed, as in CompliancePixieRoutesTest.
  class CompliancePixieAccessTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    include DataCycleCore::CompliancePixieTestHelper

    FEATURE = DataCycleCore::Feature::CompliancePixie
    OPTED_IN = [['POI', 'description'], ['POI', 'address[street_address]'], ['Antwort', 'text']].freeze

    before(:all) do
      @current_user = User.find_by(email: 'admin@datacycle.at')
    end

    setup do
      sign_in(@current_user)
      @content = create_content('POI', { name: 'Hotel Lavendel', description: '<p>Unser nachhaltiges Hotel.</p>' })
    end

    def check(**params)
      post compliance_check_things_path, params: { thing_id: @content.id, field: { embedded_path: [], key: 'description' }, locale: 'de', check: 'empco' }.merge(params).to_json, headers: JSON_HEADERS.merge('CONTENT_TYPE' => 'application/json')
    end

    def error_code
      response.parsed_body.dig('error', 'code')
    end

    test 'a signed-in user who may not see the content gets neither its listing nor a check' do
      ability = DataCycleCore::Ability.method(:new)
      hidden = ->(*args, **kwargs) { ability.call(*args, **kwargs).tap { |granted| granted.cannot(:show, DataCycleCore::Thing, id: @content.id) } }

      DataCycleCore::Ability.stub(:new, hidden) do
        with_compliance do
          get compliance_pixie_thing_path(@content), params: { locale: 'de', check: 'empco' }

          assert_response :forbidden

          check

          assert_equal ['forbidden', 403], [error_code, response.status]
        end
      end

      assert_empty @service_calls
    end

    # A template that restricts where it may be created answers :create only with the new form's
    # scope, as ContentsController#create asks it.
    test 'an unsaved content is checked with the creatable scope of its new form' do
      creatable = DataCycleCore::Thing.instance_method(:creatable?)
      DataCycleCore::Thing.define_method(:creatable?) { |scope| creatable.bind_call(self, scope) && scope == 'backend' }
      unsaved = ->(**params) { post compliance_check_things_path, params: { template_name: 'POI', field: { embedded_path: [], key: 'description' }, locale: 'de', check: 'empco', text: 'grün' }.merge(params).to_json, headers: JSON_HEADERS.merge('CONTENT_TYPE' => 'application/json') }

      with_compliance do
        unsaved.call

        assert_equal ['forbidden', 403], [error_code, response.status]

        unsaved.call(scope: ['backend'])

        assert_equal ['invalid_request', 400], [error_code, response.status]

        unsaved.call(scope: 'backend')

        assert_response :success
      end

      assert_equal 1, @service_calls.size
      assert_predicate @service_calls.first[:field], :editable
    ensure
      DataCycleCore::Thing.send(:remove_method, :creatable?)
    end

    # Feature routes are drawn at boot (config/routes.rb) only for enabled features: an instance
    # without the compliancePixie has no such routes at all, which answers 404, not 403.
    test 'a feature disabled at boot has no routes' do
      check_path = compliance_check_things_path
      listing_path = compliance_pixie_thing_path(@content)

      FEATURE.stub(:enabled?, false) do
        Rails.application.reload_routes!

        post check_path, params: { thing_id: @content.id }.to_json, headers: JSON_HEADERS.merge('CONTENT_TYPE' => 'application/json')

        assert_response :not_found

        get listing_path, params: { locale: 'de', check: 'empco' }

        assert_response :not_found
      end
    ensure
      Rails.application.reload_routes!
    end

    # address[street_address] lives in the POI's own data, inside the address object: listed and
    # checked as an editable field of the content, and hidden together with its object.
    test 'a text inside an object attribute is listed, checked and hidden with its object' do
      content = create_content('POI', { name: 'Hotel am Weg', address: { street_address: 'Klimaneutraler Weg 1' } })
      descriptor = { 'embedded_path' => [], 'key' => 'address[street_address]' }
      listed = lambda do
        get compliance_pixie_thing_path(content), params: { locale: 'de', check: 'empco' }
        css_select('li.compliance-pixie-field').to_h { |item| [JSON.parse(item['data-field']), item['data-editable']] }
      end

      with_compliance do
        assert_equal 'true', listed.call[descriptor]

        check(thing_id: content.id, field: descriptor)

        assert_response :success
        assert_predicate @service_calls.last[:field], :editable

        with_hidden_path(['address'], content:) do
          assert_not listed.call.key?(descriptor)

          check(thing_id: content.id, field: descriptor)

          assert_equal ['forbidden', 403], [error_code, response.status]
        end
      end

      assert_equal 1, @service_calls.size
    end

    # The edit form renders every text of a read-only object read-only, so the object's own
    # editability counts as much as the text's: listed read-only, skipped on apply.
    test 'a text inside a read-only object attribute is neither editable nor written' do
      content = create_content('POI', { name: 'Hotel an der Straße', address: { street_address: 'Klimaneutraler Weg 1' } })
      descriptor = { 'embedded_path' => [], 'key' => 'address[street_address]' }
      editor = FEATURE.method(:editor_attribute_allowed?)
      read_only_address = ->(key:, **kwargs) { key.attribute_path_from_key != ['address'] && editor.call(key:, **kwargs) }

      result = with_compliance do
        FEATURE.stub(:editor_attribute_allowed?, read_only_address) do
          get compliance_pixie_thing_path(content), params: { locale: 'de', check: 'empco' }
          item = css_select('li.compliance-pixie-field').find { |li| JSON.parse(li['data-field']) == descriptor }

          assert_equal 'false', item['data-editable']

          patch compliance_apply_thing_path(content), params: {
            locale: 'de', check: 'empco',
            fields: [{ field: descriptor, saved_value_digest: item['data-saved-value-digest'], final_value: 'Grüner Weg 1' }]
          }.to_json, headers: JSON_HEADERS.merge('CONTENT_TYPE' => 'application/json')
          response.parsed_body
        end
      end

      assert_equal ['not_editable'], result['skipped'].pluck('reason')
      assert_equal 'Klimaneutraler Weg 1', content.reload.address.street_address
    end

    # human_attribute_name suffixes a translatable attribute with I18n.locale, which a listing
    # request leaves at the UI default: the English listing has to say (en), as the edit form does.
    test 'a label names the translation listed' do
      I18n.with_locale(:en) { @content.set_data_hash(data_hash: { description: '<p>Our sustainable hotel.</p>' }, partial_update: true) }

      with_compliance do
        labels = ->(locale) { get(compliance_pixie_thing_path(@content), params: { locale:, check: 'empco' }) && css_select('li.compliance-pixie-field').map { |item| item.text.squish } }

        assert(labels.call('en').any? { |label| label.include?('(en)') })
        assert(labels.call('de').any? { |label| label.include?('(de)') })
      end
    end

    test 'a field two blocks deep is listed and checked through both levels' do
      quiz = create_content('Quiz', { name: 'Klimaquiz', question: [{ name: 'Frage 1', text: '<p>Was ist grün?</p>', accepted_answer: [{ text: '<p>Unser klimaneutrales Hotel.</p>' }] }] })
      question = quiz.question.first
      answer = question.accepted_answer.first
      descriptor = { 'embedded_path' => [{ 'key' => 'question', 'id' => question.id }, { 'key' => 'accepted_answer', 'id' => answer.id }], 'key' => 'text' }

      with_compliance do
        get compliance_pixie_thing_path(quiz), params: { locale: 'de', check: 'empco' }

        assert_response :success
        assert_equal([descriptor], css_select('li.compliance-pixie-field').map { |item| JSON.parse(item['data-field']) })

        check(thing_id: quiz.id, field: descriptor)

        assert_response :success
      end

      assert_equal 1, @service_calls.size
      assert_equal answer.id, @service_calls.first[:field].owner.id
      assert_equal 'text', @service_calls.first[:field].key
    end
  end
end
