# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # The content header's dataPixies wand: a click dropdown with classifying and one entry per
  # compliance check the content has fields for. Opt-ins and the compliance ability are stubbed;
  # classifying keeps its own, unchanged condition.
  class DataPixiesDropdownTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    FEATURE = DataCycleCore::Feature::CompliancePixie

    before(:all) do
      @current_user = User.find_by(email: 'admin@datacycle.at')
    end

    setup do
      sign_in(@current_user)
      @content = create_content('POI', { name: 'Hotel', additional_information: [{ name: 'A', description: '<p>Nachhaltig.</p>' }] })
    end

    def with_compliance(fields: [['Ergänzende Information', 'description']], &)
      allowed = ->(owner, key) { fields.include?([owner&.template_name, key]) }

      FEATURE.stub(:allowed_attribute_key?, allowed) do
        FEATURE.stub(:allowed_attribute_keys, ->(owner = nil) { fields.filter_map { |template, key| key if template == owner&.template_name } }) do
          FEATURE.stub(:user_can_check?, ->(owner, key, _user, **) { allowed.call(owner, key) }, &)
        end
      end
    end

    def without_classification(&)
      DataCycleCore::Feature::ClassificationPixie.stub(:allowed?, false, &)
    end

    test 'both pixies are entries of one click dropdown' do
      with_compliance { get thing_path(@content) }

      assert_response :success
      assert_select '.data-pixies-button[data-toggle=?]', "data_pixies_#{@content.id}", 1
      assert_select "#data_pixies_#{@content.id}[data-hover='false']", 1
      # below the wand, in the edit view's dropdown (_ai_lector) with one section per pixie
      assert_select "#data_pixies_#{@content.id}.ai-lector-dropdown[data-position='bottom'][data-alignment='center']", 1
      assert_select "#data_pixies_#{@content.id} .ai-lector-section-header.classification", 1
      assert_select "#data_pixies_#{@content.id} .ai-lector-section-header.compliance", 1
      assert_select '.data-pixies-entry[data-toggle=?]', "classification_pixie_#{@content.id}", 1
      assert_select '.compliance-pixie-content-button[data-check="empco"]', 1
      assert_select "#classification_pixie_#{@content.id}.reveal", 1
    end

    test 'classifying alone keeps its entry and modal' do
      with_compliance(fields: []) { get thing_path(@content) }

      assert_select '.data-pixies-entry[data-toggle=?]', "classification_pixie_#{@content.id}", 1
      assert_select '.compliance-pixie-content-button', 0
    end

    test 'compliance alone offers its checks' do
      without_classification { with_compliance { get thing_path(@content) } }

      assert_select '.data-pixies-button', 1
      assert_select '.data-pixies-entry[data-toggle]', 0
      assert_select '.compliance-pixie-content-button[data-frame-url*=?]', 'compliance_pixie', 1
      # the locale travels separately, so the page's in-place translation switch can change it
      assert_select '.compliance-pixie-content-button[data-locale=?]:not([data-frame-url*=locale])', I18n.locale.to_s, 1
    end

    test 'no pixie, no wand; a content without checkable text, no compliance entry' do
      without_classification { with_compliance(fields: []) { get thing_path(@content) } }

      assert_select '.data-pixies-button', 0

      empty = create_content('POI', { name: 'Leer', additional_information: [{ name: 'A', description: '' }] })
      without_classification { with_compliance { get thing_path(empty) } }

      assert_select '.data-pixies-button', 0
    end
  end
end
