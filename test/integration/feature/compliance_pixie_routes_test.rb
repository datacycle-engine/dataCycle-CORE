# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # The compliancePixie's listing and check routes, up to the check service: which fields a user may
  # reach, how a descriptor resolves (and fails to), and which text the service is handed. The
  # service itself is stubbed, so every test also pins that a refusal never reaches it.
  class CompliancePixieRoutesTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    include DataCycleCore::CompliancePixieTestHelper

    FEATURE = DataCycleCore::Feature::CompliancePixie
    OPTED_IN = [['POI', 'description'], ['Ergänzende Information', 'description']].freeze

    before(:all) do
      @current_user = User.find_by(email: 'admin@datacycle.at')
    end

    setup do
      sign_in(@current_user)
      @content = create_content('POI', {
        name: 'Hotel Lavendel',
        description: '<p>Unser nachhaltiges Hotel im Herzen der Alpen.</p>',
        additional_information: [
          { name: 'Anreise', description: '<p>Klimaneutral anreisen mit unserem Partnerangebot.</p>' },
          { name: 'Leer', description: '' },
          { name: 'Siegel', description: '<p>Ausgezeichnet mit unserem Grünen Gipfel-Siegel.</p>' }
        ]
      })
      @blocks = @content.additional_information.to_a
    end

    def field(key = 'description', blocks = [])
      { embedded_path: blocks.map { |block| { key: 'additional_information', id: block.id } }, key: }
    end

    def check(**params)
      post compliance_check_things_path, params: { thing_id: @content.id, field: field, locale: 'de', check: 'empco' }.merge(params).to_json, headers: JSON_HEADERS.merge('CONTENT_TYPE' => 'application/json')
    end

    def error_code
      response.parsed_body.dig('error', 'code')
    end

    test 'the listing names every nonempty opted-in field in display order without checking any' do
      with_compliance do
        get compliance_pixie_thing_path(@content), params: { locale: 'de', check: 'empco' }
      end

      assert_response :success
      fields = css_select('li.compliance-pixie-field').map { |item| JSON.parse(item['data-field']) }

      assert_equal [
        { 'embedded_path' => [], 'key' => 'description' },
        { 'embedded_path' => [{ 'key' => 'additional_information', 'id' => @blocks[0].id }], 'key' => 'description' },
        { 'embedded_path' => [{ 'key' => 'additional_information', 'id' => @blocks[2].id }], 'key' => 'description' }
      ], fields
      assert_empty @service_calls
    end

    test 'a listed field carries the digest of its raw stored value' do
      with_compliance do
        get compliance_pixie_thing_path(@content), params: { locale: 'de', check: 'empco' }
      end

      digest = css_select('li.compliance-pixie-field').first['data-saved-value-digest']

      # sha256 of ["compliance-v1","de","<p>Unser nachhaltiges Hotel im Herzen der Alpen.</p>"]
      assert_equal 'sha256:82a552040889b33cd75dd721d06abdca8b42ec52baf7f8355d3b933e1053de84', digest
    end

    test 'a field without the compliance ability is neither listed nor checked' do
      with_compliance(denied: ['description', 'additional_information[description]']) do
        get compliance_pixie_thing_path(@content), params: { locale: 'de', check: 'empco' }

        assert_select 'li.compliance-pixie-field', count: 0

        check(field: field('description', [@blocks[0]]))

        assert_equal ['forbidden', 403], [error_code, response.status]

        check

        assert_response :forbidden
        assert_equal 'forbidden', error_code
      end
      assert_empty @service_calls
    end

    test 'a block field hidden from the viewer is neither listed nor checked' do
      with_compliance do
        with_hidden_path(['additional_information', 'description']) do
          get compliance_pixie_thing_path(@content), params: { locale: 'de', check: 'empco' }

          listed = css_select('li.compliance-pixie-field').map { |item| JSON.parse(item['data-field']) }

          assert_equal [{ 'embedded_path' => [], 'key' => 'description' }], listed

          check(field: field('description', [@blocks[2]]))

          assert_equal ['forbidden', 403], [error_code, response.status]
        end
      end

      assert_empty @service_calls
    end

    test 'a hidden relation hides every block below it' do
      with_compliance do
        with_hidden_path(['additional_information']) do
          get compliance_pixie_thing_path(@content), params: { locale: 'de', check: 'empco' }

          assert_select 'li.compliance-pixie-field', count: 1

          check(field: field('description', [@blocks[0]]))

          assert_equal ['forbidden', 403], [error_code, response.status]
        end
      end

      assert_empty @service_calls
    end

    test 'only the content itself is a root, and only one the user may see' do
      with_compliance do
        check(thing_id: SecureRandom.uuid)

        assert_equal ['not_found', 404], [error_code, response.status]

        check(thing_id: @blocks[0].id, field: field)

        assert_equal ['invalid_request', 400], [error_code, response.status]

        get compliance_pixie_thing_path(@blocks[0]), params: { locale: 'de', check: 'empco' }

        assert_response :bad_request
      end

      assert_empty @service_calls
    end

    test 'a path naming another relation, a foreign template or a saved block below an unsaved one does not resolve' do
      new_block = { key: 'additional_information', template_name: 'Ergänzende Information' }

      with_compliance do
        # overlay is hidden from the viewer, which is answered before its blocks are looked up
        check(field: { embedded_path: [{ key: 'overlay', id: @blocks[0].id }], key: 'description' })

        assert_equal ['forbidden', 403], [error_code, response.status]

        check(field: { embedded_path: [{ key: 'additional_information', template_name: 'POI' }], key: 'description' }, text: 'grün')

        assert_equal ['invalid_field', 422], [error_code, response.status]

        check(field: { embedded_path: [new_block, { key: 'additional_information', id: @blocks[0].id }], key: 'description' }, text: 'grün')

        assert_equal ['invalid_field', 422], [error_code, response.status]

        check(field: { embedded_path: [{ key: 'name', id: @blocks[0].id }], key: 'description' })

        assert_equal ['invalid_field', 422], [error_code, response.status]
      end

      assert_empty @service_calls
    end

    test 'the listing refuses a check the feature does not configure' do
      with_compliance do
        get compliance_pixie_thing_path(@content), params: { locale: 'de', check: 'unknown' }
      end

      assert_response :unprocessable_content
      assert_select '[data-error-code="invalid_check"]'
    end

    test 'reordering blocks changes the listing order but not what a descriptor resolves to' do
      DataCycleCore::ContentContent.where(content_a_id: @content.id, content_b_id: @blocks[0].id).update_all(order_a: 10)

      with_compliance do
        get compliance_pixie_thing_path(@content), params: { locale: 'de', check: 'empco' }
        listed = css_select('li.compliance-pixie-field').map { |item| JSON.parse(item['data-field']).dig('embedded_path', 0, 'id') }

        assert_equal [nil, @blocks[2].id, @blocks[0].id], listed

        check(field: field('description', [@blocks[0]]))

        assert_response :success
      end

      assert_equal @blocks[0].id, @service_calls.last[:field].owner.id
    end

    test 'an omitted text checks the stored value and an empty one checks the empty editor' do
      with_compliance do
        check(field: field('description', [@blocks[2]]))

        assert_response :success

        check(field: field('description', [@blocks[2]]), text: '')

        assert_response :success
      end

      assert_nil @service_calls.first[:text]
      assert_equal @blocks[2].id, @service_calls.first[:field].owner.id
      assert_equal '', @service_calls.second[:text]
    end

    test 'a block of another content does not resolve' do
      other = create_content('POI', { name: 'Anderes Hotel', additional_information: [{ name: 'Fremd', description: '<p>grün</p>' }] })

      with_compliance do
        check(field: field('description', other.additional_information.to_a))
      end

      assert_response :unprocessable_content
      assert_equal 'invalid_field', error_code
      assert_empty @service_calls
    end

    test 'malformed requests are refused before anything is resolved' do
      with_compliance do
        check(locale: 'xx')

        assert_equal ['invalid_request', 400], [error_code, response.status]

        check(check: nil)

        assert_equal ['invalid_request', 400], [error_code, response.status]

        check(text: nil)

        assert_equal ['invalid_request', 400], [error_code, response.status]

        check(text: ['a'])

        assert_equal ['invalid_request', 400], [error_code, response.status]

        check(field: { embedded_path: [{ key: 'additional_information', id: '0' }], key: 'description' })

        assert_equal ['invalid_request', 400], [error_code, response.status]

        check(field: { key: 'thing[datahash][description]' })

        assert_equal ['invalid_field', 422], [error_code, response.status]

        check(field: field('name'))

        assert_equal ['invalid_field', 422], [error_code, response.status]

        check(check: 'unknown')

        assert_equal ['invalid_check', 422], [error_code, response.status]
      end

      assert_empty @service_calls
    end

    test 'a template name cannot stand in for an existing content' do
      with_compliance do
        check(template_name: 'Artikel', text: 'grün')

        assert_equal ['invalid_request', 400], [error_code, response.status]

        post compliance_check_things_path, params: { template_name: 'POI', field: field, locale: 'de', check: 'empco' }.to_json, headers: JSON_HEADERS.merge('CONTENT_TYPE' => 'application/json')

        assert_equal ['invalid_request', 400], [error_code, response.status]
      end

      assert_empty @service_calls
    end

    test 'an unsaved content and an unsaved block are checked with their editor text' do
      new_block = { embedded_path: [{ key: 'additional_information', template_name: 'Ergänzende Information' }], key: 'description' }

      with_compliance do
        post compliance_check_things_path, params: { template_name: 'POI', field: new_block, locale: 'de', check: 'empco', text: 'grün' }.to_json, headers: JSON_HEADERS.merge('CONTENT_TYPE' => 'application/json')

        assert_response :success

        check(field: new_block, text: 'grün')

        assert_response :success

        check(field: new_block)

        assert_equal ['invalid_request', 400], [error_code, response.status]
      end

      assert_equal 2, @service_calls.size
      assert(@service_calls.none? { |call| call[:field].persisted? })
    end

    test 'a disabled backend answers feature_unavailable' do
      with_compliance do
        DataCycleCore::Feature::AiLector.stub(:enabled?, false) do
          check

          assert_equal ['feature_unavailable', 403], [error_code, response.status]

          get compliance_pixie_thing_path(@content), params: { locale: 'de', check: 'empco' }

          assert_response :forbidden
          assert_select '[data-error-code="feature_unavailable"]'
        end
      end

      assert_empty @service_calls
    end

    test 'a stored value is checked end to end and the answer is placed against it' do
      lector = Object.new
      lector.define_singleton_method(:formatted_prompt) { |prompt| prompt }
      lector.define_singleton_method(:external_source) { nil }
      lector.define_singleton_method(:get_json_response) do |**|
        { 'findings' => [{ 'quote' => 'Klimaneutral anreisen', 'rule' => 'Klimaneutral durch Ausgleich', 'suggestion' => 'Mit der Bahn anreisen', 'needs_evidence' => true }] }
      end

      Rails.stub(:cache, ActiveSupport::Cache::MemoryStore.new) do
        DataCycleCore::Feature::AiLector.stub(:new, ->(**) { lector }) do
          with_compliance(result: nil) { check(field: field('description', [@blocks[0]])) }
        end
      end

      assert_response :success
      body = response.parsed_body

      assert_equal ['findings', 'stored'], body.values_at('state', 'value_source')
      assert_equal body['saved_value_digest'], body['input_digest']
      assert_equal '<p><span class="dc-compliance-finding" data-finding="f1">Klimaneutral anreisen</span> mit unserem Partnerangebot.</p>', body['marked_html']
      assert_equal([['f1', 'marked', true]], body['findings'].map { |finding| finding.values_at('id', 'placement', 'selectable') })
    end

    test 'an anonymous request is not answered' do
      sign_out :user

      with_compliance do
        check
      end

      assert_not response.successful?
      assert_empty @service_calls
    end
  end
end
