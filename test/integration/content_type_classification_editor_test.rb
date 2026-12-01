# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # #53645: data_type follows the template (DataAttributeOptions#content_type_classification?), so the
  # edit form leaves it out even where the Inhaltstypen scheme is visible for `edit`. The new dialog
  # still offers the types below the template's own, which takes no attribute right.
  class ContentTypeClassificationEditorTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    DATA_TYPE_KEY = 'thing[datahash][data_type]'

    before(:all) do
      @current_user = User.find_by(email: 'admin@datacycle.at')
      DataCycleCore::ConceptScheme.find_by(name: 'Inhaltstypen').update!(visibility: ['filter', 'edit', 'update'])
    end

    setup do
      sign_in(@current_user)
      @content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'ContentTypeClassificationEditor' })
    end

    test 'data_type is not editable although its scheme visibility and the role rules allow it' do
      definition = @content.properties_for('data_type')

      assert DataCycleCore::ClassificationService.visible_classification_tree?('Inhaltstypen', 'update')
      assert @current_user.can?(:update, DataCycleCore::DataAttribute.new('data_type', definition, {}, @content, :update))
      assert_not DataCycleCore::Feature::Base.attribute_editable?(@content, 'data_type', @current_user)
      assert DataCycleCore::Feature::Base.attribute_editable?(@content, 'name', @current_user)
    end

    test 'the edit form renders no editor for data_type' do
      get edit_thing_path(@content)

      assert_response :success
      assert_select 'div.form-element[data-key=?]', 'thing[datahash][name]', 1
      assert_select 'div.form-element[data-key=?]', DATA_TYPE_KEY, 0
      assert_select '[name=?]', "#{DATA_TYPE_KEY}[]", 0
    end

    test 'the new dialog still offers the types below the template type, and the create keeps the pick' do
      artikel = DataCycleCore::Concept.for_tree('Inhaltstypen').with_name('Artikel').first
      kolumne = build_concept(artikel.concept_scheme, 'Kolumne', parent_concept: artikel)

      get new_thing_path, xhr: true, params: { template: 'Artikel' }, headers: { referer: root_path }

      assert_response :success
      options = Nokogiri::HTML.fragment(response.parsed_body['html']).css("select[name='#{DATA_TYPE_KEY}[]'] option")

      assert_equal [artikel.id, kolumne.id].sort, options.pluck('value').sort

      post things_path, params: {
        template: 'Artikel',
        thing: { datahash: { data_type: [kolumne.id] }, translations: { de: { name: 'ContentTypeClassificationNew' } } }
      }, headers: { referer: root_path }

      assert_response :redirect
      content = DataCycleCore::Thing.find(response.location[%r{/things/(\h{8}-\h{4}-\h{4}-\h{4}-\h{12})/edit}, 1])

      assert_equal [kolumne.id], content.data_type.pluck(:id)
    end
  end
end
