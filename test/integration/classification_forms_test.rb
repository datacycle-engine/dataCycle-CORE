# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # The classification admin loads both of its forms through remote_render, which no request test of
  # ClassificationsController renders.
  class ClassificationFormsTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    setup do
      @admin = DataCycleCore::User.find_by(email: 'admin@datacycle.at')
      sign_in(@admin)
      @concept_scheme = DataCycleCore::ConceptScheme.find_by(name: 'Tags')
      @concept = @concept_scheme.concepts.first
    end

    test 'the concept form offers every locale in its language menu' do
      html = render_form('concept_form', concept_scheme: @concept_scheme, concept: @concept)

      assert_includes html, "locales-menu-#{@concept.id}-#{@concept_scheme.id}"
      I18n.available_locales.each { |locale| assert_includes html, %(data-locale="#{locale}") }
    end

    test 'the concept scheme form offers its description in every locale' do
      I18n.with_locale(:en) { @concept_scheme.update!(description: 'Free tagging') }

      html = render_form('concept_scheme_form', concept_scheme: @concept_scheme)

      assert_includes html, "concept-scheme-locales-menu-#{@concept_scheme.id}"
      I18n.available_locales.each { |locale| assert_includes html, %(name="concept_scheme[translation][#{locale}][description]") }
      assert_includes html, 'Free tagging'
    end

    # A form reset pastes data-default-value into the editor as HTML, so it has to decode to the
    # sanitized markup as well.
    test 'the concept scheme form hands its editor the stored description sanitized' do
      I18n.with_locale(:de) { @concept_scheme.update!(description: '<p>Tal</p><img src="x" onerror="alert(1)">&lt;img src=x onerror=alert(2)&gt;') }

      html = render_form('concept_scheme_form', concept_scheme: @concept_scheme)
      editor = Nokogiri::HTML5.fragment(html).at_css('.translated-fields.de .quill-editor')

      assert_equal '<p>Tal</p>&lt;img src=x onerror=alert(2)&gt;', editor.inner_html.strip
      assert_equal '<p>Tal</p>&lt;img src=x onerror=alert(2)&gt;', editor['data-default-value']
    end

    # #52577: Concept sanitizes a description on save, so the test stores one past the model - the way
    # a description stored before that rule, or with StringSanitizer disabled, reaches the form.
    test 'the concept form hands its editor the stored description sanitized' do
      @concept.update_column(:description_i18n, { 'de' => '<p>Tal</p><img src="x" onerror="alert(1)">&lt;img src=x onerror=alert(2)&gt;' })

      html = render_form('concept_form', concept_scheme: @concept_scheme, concept: @concept)
      editor = Nokogiri::HTML5.fragment(html).at_css('.translated-fields.de .quill-editor')

      assert_equal '<p>Tal</p>&lt;img src=x onerror=alert(2)&gt;', editor.inner_html.strip
      assert_equal '<p>Tal</p>&lt;img src=x onerror=alert(2)&gt;', editor['data-default-value']
    end

    # The editor rewrites the description it holds on save: a language with links or a list from
    # classifications.yml would lose them although nobody opened it.
    test 'the concept scheme form sends the description of the open language only' do
      form = Nokogiri::HTML5.fragment(render_form('concept_scheme_form', concept_scheme: @concept_scheme))
      open_locale = form.at_css('.ca-translation-link.active')['data-locale']
      sent = form.css('input[type=hidden][name$="[description]"]:not([disabled])').pluck('name')

      assert_equal ["concept_scheme[translation][#{open_locale}][description]"], sent
    end

    private

    def render_form(partial, **records)
      post remote_render_path(format: :json), params: {
        partial: "data_cycle_core/classifications/#{partial}",
        options: records.transform_values { |record| { class: record.class.name, id: record.id } }
      }

      assert_response :success
      response.parsed_body['html']
    end
  end
end
